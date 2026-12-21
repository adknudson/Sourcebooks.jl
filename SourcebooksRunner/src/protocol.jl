abstract type RunnerRequest end
abstract type RunnerResponse end

"""
    RunnerError

A structured failure for an expected runner error. `code` names the failure
kind and `extra` holds operation-specific fields.
"""
struct RunnerError <: Exception
    code::String
    message::String
    extra::Dict{String,Any}
end

RunnerError(code::AbstractString, message::AbstractString) =
    RunnerError(String(code), String(message), Dict{String,Any}())

Base.showerror(io::IO, err::RunnerError) = print(io, err.message)

struct ErrorResponse <: RunnerResponse
    error::RunnerError
end

struct OpenWorkspace <: RunnerRequest
    root::String
    module_name::String
    imports::Vector{String}
end

OpenWorkspace(root::AbstractString, module_name::AbstractString,
    imports::AbstractVector{<:AbstractString}) =
    OpenWorkspace(String(root), String(module_name), String[String(line) for line in imports])

"""
    CellSpec

One cell execution request. `method_paths` lists binding paths for functions
that the server topology reports for the cell.
"""
struct CellSpec
    cell_id::UUID
    code::String
    path::String
    method_paths::Vector{Vector{Symbol}}
    symbols::Vector{Symbol}
    suppressed::Bool
end

function CellSpec(cell_id::UUID, code::AbstractString, path::AbstractString,
    method_paths::AbstractVector=Vector{Vector{Symbol}}(),
    symbols::AbstractVector=Symbol[];
    suppressed::Bool=false,
)
    paths = Vector{Symbol}[Symbol[Symbol(name) for name in path] for path in method_paths]
    names = Symbol[Symbol(name) for name in symbols]
    return CellSpec(cell_id, String(code), String(path), paths, names, suppressed)
end

struct RunCells <: RunnerRequest
    cells::Vector{CellSpec}
end

struct ClearWorkspace <: RunnerRequest
    symbols::Vector{Symbol}
    cells::Vector{UUID}
end

ClearWorkspace(; symbols=Symbol[], cells=UUID[]) =
    ClearWorkspace(Symbol[Symbol(name) for name in symbols], UUID[UUID(id) for id in cells])

struct ResetWorkspace <: RunnerRequest
    module_name::String
    imports::Vector{String}
end

ResetWorkspace(module_name::AbstractString, imports::AbstractVector{<:AbstractString}) =
    ResetWorkspace(String(module_name), String[String(line) for line in imports])

struct CloseWorkspace <: RunnerRequest end
struct Ping <: RunnerRequest end

struct CompleteRequest <: RunnerRequest
    code::String
    offset::Int
    operators::Bool
end

CompleteRequest(code::AbstractString, offset::Integer; operators::Bool=false) =
    CompleteRequest(String(code), Int(offset), operators)

struct DocsRequest <: RunnerRequest
    query::String
end

DocsRequest(query::AbstractString) = DocsRequest(String(query))

struct OutputPageRequest <: RunnerRequest
    cell_id::UUID
    page::Int
end

"""
    WorkspaceValue

One bound value summary returned with a successful cell result. `value_type` is
the runtime type, the previews are compact text, and `too_large` reports
whether a visual editor should reject the value.
"""
struct WorkspaceValue
    name::Symbol
    value_type::Any
    type_preview::Union{Nothing,String}
    preview::Union{Nothing,String}
    too_large::Bool
end

struct WorkspaceOpened <: RunnerResponse end
struct WorkspaceReset <: RunnerResponse end
struct WorkspaceCleared <: RunnerResponse end
struct WorkspaceClosed <: RunnerResponse end

struct Pong <: RunnerResponse
    pid::Int
end

"""
    CellResult

The compact result of one cell run. `output` is the formatted output payload,
or `nothing` when the cell produced no visible output or failed.
"""
struct CellResult
    cell_id::UUID
    status::Symbol
    output::Any
    error::Union{Nothing,RunnerError}
    logs::Vector{CellLog}
    runtime::Float64
    values::Vector{WorkspaceValue}
end

struct RunResponse <: RunnerResponse
    results::Vector{CellResult}
end

struct CompleteResponse <: RunnerResponse
    payload::Dict{String,Any}
end

struct DocsResponse <: RunnerResponse
    payload::Dict{String,Any}
end

struct OutputPageResponse <: RunnerResponse
    output::Any
end

struct ValueRequest <: RunnerRequest
    name::Symbol
end

ValueRequest(name::AbstractString) = ValueRequest(Symbol(name))

struct ValueResponse <: RunnerResponse
    value::Any
end

struct FormatCellRequest <: RunnerRequest
    cell_id::UUID
    table_rows::Int
end

struct FormatCellResponse <: RunnerResponse
    output::Any
end
