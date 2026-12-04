"""
    AbstractDeclaration

Common supertype for `InputDeclaration` and `CalcDeclaration`.
"""
abstract type AbstractDeclaration end

"""
    InputDeclaration

One data file declared as a named input. The engine reads `path` relative to the
project root and passes the bytes to `decode`. Creating the declaration does not
read the file or call `decode`.
"""
struct InputDeclaration <: AbstractDeclaration
    name::Symbol
    path::String
    decode::Function
    at::Tuple{String,Int}
end

"""
    CalcDeclaration

One named calculation. `deps` lists the inputs in call order, and `f` receives
their values in that order. Creating the declaration does not call `f`.
"""
struct CalcDeclaration <: AbstractDeclaration
    name::Symbol
    deps::Tuple
    f::Function
    at::Tuple{String,Int}
end

"""
    input(name, path, decode; at=(@__FILE__, @__LINE__))

Declare one data file as a named input. `name` is a `Symbol`. The engine passes
the file bytes to `decode` as a `Vector{UInt8}`. `at` records the source
location for diagnostics.
"""
function input(name::Symbol, path::AbstractString, decode; at=(@__FILE__, @__LINE__))
    return InputDeclaration(name, String(path), decode, at)
end

"""
    calc(name, deps, f; at=(@__FILE__, @__LINE__))

Declare one calculation. `deps` is an ordered tuple of names. The engine passes
the dependency values to `f` in that order. `at` records the source location
for diagnostics.
"""
function calc(name::Symbol, deps::Tuple, f; at=(@__FILE__, @__LINE__))
    return CalcDeclaration(name, deps, f, at)
end
