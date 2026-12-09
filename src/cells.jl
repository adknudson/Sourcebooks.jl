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
    Cell(code; id=uuid4(), sheet=nothing, layer=:calculation, folded=false, disabled=false, metadata=Dict())

One reactive cell loaded from a sheet file. `code` holds the exact cell source.
`id` is the cell UUID, and `sheet` is the sheet file name when the cell belongs
to a parsed sheet. `layer` is `:calculation` or `:summary`. `folded`
and `disabled` store the UI state, while `metadata` holds any extra TOML keys.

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
        cell_metadata[key_name] = value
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
    validate_cell_metadata(metadata)

Check metadata before a cell update. `width` must be `full`, `half`, or `third`,
and `title` must be text. All values must be writable as TOML. Throw
`ArgumentError` if a value fails validation.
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
