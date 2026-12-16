"""
    CELL_LAYERS

The two allowed Sourcebooks cell layers. The default layer is `:calculation`.
"""
const CELL_LAYERS = (:calculation, :summary)

"""
    CELL_WIDTHS

The allowed summary card widths. `full` is the default.
"""
const CELL_WIDTHS = ("full", "half", "third")

"""
    CellEffect

How a cell affects state outside its own output. `PURE` is deterministic and
cacheable. `EVERYWHERE` holds a process-local effect such as an import or a
theme. `RESOURCE` holds a live handle. `VOLATILE` is explicit non-determinism
such as `rand` or `now`. `IMPURE` mutates shared or external state.

The engine never infers an effect from cell source. A cell carries its effect
in the `"effect"` metadata tag, and an untagged cell is `PURE`.
"""
@enum CellEffect::UInt8 begin
    PURE
    EVERYWHERE
    RESOURCE
    VOLATILE
    IMPURE
end

const CELL_EFFECT_NAMES = ("pure", "everywhere", "resource", "volatile", "impure")

const CELL_EFFECT_BY_NAME = Dict{String,CellEffect}(
    "pure" => PURE,
    "everywhere" => EVERYWHERE,
    "resource" => RESOURCE,
    "volatile" => VOLATILE,
    "impure" => IMPURE,
)

function cell_effect_name(effect::CellEffect)
    return lowercase(string(effect))
end

function cell_effect_from_tag(value)
    value isa Union{AbstractString,Symbol} || throw(ArgumentError(
        "The cell effect must be one of $(join(CELL_EFFECT_NAMES, ", ")), got $(repr(value)).",
    ))
    name = String(value)
    effect = get(CELL_EFFECT_BY_NAME, name, nothing)
    effect === nothing && throw(ArgumentError(
        "The cell effect must be one of $(join(CELL_EFFECT_NAMES, ", ")), got $(repr(name)).",
    ))
    return effect
end

"""
    Cell(code; id=uuid4(), sheet=nothing, layer=:calculation, folded=false, disabled=false, metadata=Dict())

One reactive cell loaded from a sheet file. `code` holds the exact cell source.
`id` is the cell UUID, and `sheet` is the sheet file name when the cell belongs
to a parsed sheet. `layer` is `:calculation` or `:summary`. `folded`
and `disabled` store the UI state, while `metadata` holds any extra TOML keys.
The `"effect"` metadata key declares the cell effect and defaults to `"pure"`.

The constructor validates the layer and copies the metadata. It does not parse
or run the code.
"""
mutable struct Cell <: PlutoDependencyExplorer.AbstractCell
    code::String
    const id::UUID
    sheet::Union{Nothing,String}
    layer::Symbol
    folded::Bool
    disabled::Bool
    metadata::Dict{String,Any}
end

function Cell(code::AbstractString;
    id::Union{UUID,AbstractString}=uuid4(),
    sheet::Union{Nothing,AbstractString}=nothing,
    layer::Union{Symbol,AbstractString}=:calculation,
    folded::Bool=false,
    disabled::Bool=false,
    metadata::AbstractDict=Dict{String,Any}(),
)
    cell_id = id isa UUID ? id : UUID(id)
    cell_layer = Symbol(layer)
    cell_layer in CELL_LAYERS || throw(ArgumentError(
        "cell layer must be one of $(join(CELL_LAYERS, ", ")), got $(repr(cell_layer))",
    ))

    cell_metadata = Dict{String,Any}()
    for (key, value) in metadata
        key_name = string(key)
        key_name in ("layer", "disabled") && throw(ArgumentError(
            "cell metadata cannot set reserved key $(repr(key_name))",
        ))
        if key_name == "effect"
            cell_metadata[key_name] = cell_effect_name(cell_effect_from_tag(value))
        else
            cell_metadata[key_name] = value
        end
    end

    return Cell(
        String(code),
        cell_id,
        isnothing(sheet) ? nothing : String(sheet),
        cell_layer,
        folded,
        disabled,
        cell_metadata,
    )
end

function Base.:(==)(a::Cell, b::Cell)
    return a.code == b.code &&
           a.id == b.id &&
           a.sheet == b.sheet &&
           a.layer == b.layer &&
           a.folded == b.folded &&
           a.disabled == b.disabled &&
           a.metadata == b.metadata
end

# Equal cells share a constant id, so hashing id stays stable across field mutations.
Base.hash(cell::Cell, h::UInt) = hash(cell.id, h)

"""
    cell_effect(cell)

Return the `CellEffect` declared by one cell. The classifier reads the
`"effect"` metadata tag and returns `PURE` when the tag is absent. It does not
infer an effect from the cell source.
"""
function cell_effect(cell::Cell)
    return cell_effect_from_tag(get(cell.metadata, "effect", "pure"))
end

"""
    validate_cell_metadata(metadata)

Check metadata before a cell update. `width` must be `full`, `half`, or `third`,
`title` must be text, and `effect` must name a `CellEffect`. All values must be
writable as TOML. Throw `ArgumentError` if a value fails validation.
"""
function validate_cell_metadata(metadata::AbstractDict)
    checked = Dict{String,Any}()
    for (key, value) in metadata
        name = string(key)
        if name == "width"
            value isa AbstractString || throw(ArgumentError("The cell width must be text."))
            width = String(value)
            width in CELL_WIDTHS || throw(ArgumentError(
                "The cell width must be one of $(join(CELL_WIDTHS, ", ")), got $(repr(width)).",
            ))
            checked[name] = width
        elseif name == "title"
            value isa AbstractString || throw(ArgumentError("The cell title must be text."))
            checked[name] = String(value)
        elseif name == "effect"
            checked[name] = cell_effect_name(cell_effect_from_tag(value))
        else
            checked[name] = value
        end
    end
    try
        TOML.print(devnull, checked)
    catch err
        err isa ErrorException || rethrow()
        throw(ArgumentError("Cell metadata must contain only TOML values."))
    end
    return checked
end
