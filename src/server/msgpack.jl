const MSGPACK_CONTENT_TYPE = "application/msgpack"

# Match Pluto.jl's MessagePack extension codes for typed arrays and dates.
const MSGPACK_TYPED_ARRAYS = (Int8, UInt8, Int16, UInt16, Int32, UInt32, Float32, Float64)
const MsgPackTypedElement = Union{Int8,UInt8,Int16,UInt16,Int32,UInt32,Float32,Float64}
const MSGPACK_DATE_EXT = Int8(0x0d)

prepare_msgpack(value::AbstractDict) = Dict{String,Any}(
    String(key) => prepare_msgpack(val) for (key, val) in value
)
prepare_msgpack(value::AbstractVector) = Any[prepare_msgpack(item) for item in value]
function prepare_msgpack(value::Vector{T}) where {T<:MsgPackTypedElement}
    code = Int8(findfirst(isequal(T), MSGPACK_TYPED_ARRAYS) + 0x10)
    return MsgPack.Extension(code, copy(reinterpret(UInt8, value)))
end
function prepare_msgpack(value::Dates.DateTime)
    millis = Int64(Dates.value(value - Dates.DateTime(1970)))
    return MsgPack.Extension(MSGPACK_DATE_EXT, copy(reinterpret(UInt8, [millis])))
end
prepare_msgpack(value::Union{UUID,VersionNumber,MIME,Symbol,Dates.Date,Dates.Time}) = string(value)
prepare_msgpack(value) = value

function normalize_unpacked(ext::MsgPack.Extension)
    if ext.type == MSGPACK_DATE_EXT
        length(ext.data) == sizeof(Int64) || throw(ArgumentError("Invalid MessagePack date extension."))
        millis = reinterpret(Int64, ext.data)[1]
        return Dates.DateTime(1970) + Dates.Millisecond(millis)
    end
    index = Int(ext.type) - 0x10
    if 1 <= index <= length(MSGPACK_TYPED_ARRAYS)
        element_type = MSGPACK_TYPED_ARRAYS[index]
        element_type === UInt8 && return copy(ext.data)
        length(ext.data) % sizeof(element_type) == 0 || throw(ArgumentError("Invalid MessagePack typed array length."))
        return collect(reinterpret(element_type, ext.data))
    end
    return ext
end

function normalize_unpacked(value::AbstractDict)
    out = Dict{String,Any}()
    for (key, val) in value
        key isa AbstractString || throw(ArgumentError("MessagePack map keys must be strings."))
        out[String(key)] = normalize_unpacked(val)
    end
    return out
end
normalize_unpacked(value::AbstractVector) = Any[normalize_unpacked(item) for item in value]
normalize_unpacked(value::Vector{UInt8}) = value
normalize_unpacked(value::Union{Signed,Unsigned}) = Int64(value)
normalize_unpacked(value::AbstractFloat) = Float64(value)
normalize_unpacked(value) = value

"""
    pack_msgpack(value)

Encode `value` into MessagePack bytes for HTTP and WebSocket responses.
"""
pack_msgpack(value) = MsgPack.pack(prepare_msgpack(value))

"""
    unpack_msgpack(bytes)

Decode MessagePack bytes into Julia values with 64-bit numbers and `String`
dictionary keys.
"""
unpack_msgpack(bytes::AbstractVector{UInt8}) = normalize_unpacked(MsgPack.unpack(bytes))
unpack_msgpack(text::AbstractString) = unpack_msgpack(Vector{UInt8}(codeunits(text)))
