using Sourcebooks
using TOML

decode_values(bytes) = TOML.parse(String(bytes))["values"]

[
    input(:left, "data/left.toml", decode_values; at=(@__FILE__, @__LINE__)),
    input(:right, "data/right.toml", decode_values; at=(@__FILE__, @__LINE__)),
    include("left.jl"),
    include("right.jl"),
    calc(:total, (:left_sum, :right_sum), +; at=(@__FILE__, @__LINE__)),
]
