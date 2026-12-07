"""
    CELL_LAYERS

The three allowed Sourcebooks cell layers. The default layer is `:transform`.
"""
const CELL_LAYERS = (:define, :transform, :present)

"""
    Cell(code; id=uuid4(), sheet=nothing, layer=:transform, folded=false, disabled=false, metadata=Dict())

One reactive cell loaded from a sheet file. `code` holds the exact cell source.
`id` is the cell UUID, and `sheet` is the sheet file name when the cell belongs
to a parsed sheet. `layer` is `:define`, `:transform`, or `:present`. `folded`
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
    layer::Union{Symbol,AbstractString}=:transform,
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
