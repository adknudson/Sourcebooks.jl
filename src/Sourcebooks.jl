module Sourcebooks

using UUIDs
using TOML
using ExpressionExplorer
using PlutoDependencyExplorer

include("cells.jl")
include("format.jl")
include("topology.jl")
include("session.jl")

export Cell
export ProjectTopology, analyze
export CyclicReferenceError, MultipleDefinitionsError, LayerError, SheetCycleError, CellParseError
export Session, SessionStats, open_project, new_project, inspect, value
export ProjectInspection, CellInspection, SymbolInspection, ValueUnavailableError

end
