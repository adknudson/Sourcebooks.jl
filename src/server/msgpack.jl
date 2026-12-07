const MSGPACK_CONTENT_TYPE = "application/msgpack"

prepare_msgpack(value::AbstractDict) = Dict{String,Any}(
    String(key) => prepare_msgpack(val) for (key, val) in value
)
prepare_msgpack(value::AbstractVector) = Any[prepare_msgpack(item) for item in value]
prepare_msgpack(value::Vector{UInt8}) = value
prepare_msgpack(value::Union{UUID,VersionNumber,MIME,Symbol}) = string(value)
prepare_msgpack(value) = value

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
