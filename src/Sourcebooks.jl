module Sourcebooks

using UUIDs
using TOML
using Dates
using Random
using ExpressionExplorer
using PlutoDependencyExplorer
import HTTP
import MsgPack

include_dependency("../Project.toml")
const SOURCEBOOKS_VERSION = pkgversion(@__MODULE__)

include("cells.jl")
include("format.jl")
include("topology.jl")
include("session.jl")
include("catalog.jl")
include("server/server.jl")

export Cell
export ProjectTopology, analyze
export CyclicReferenceError, MultipleDefinitionsError, LayerError, SheetLayerError, SheetCycleError, CellParseError
export Session, SessionStats, open_project, new_project, save_project, inspect, value
export add_cell!, update_cell!, delete_cell!, move_cell!, set_disabled!, set_folded!
export add_sheet!, delete_sheet!, move_sheet!, set_imports!
export ProjectInspection, CellInspection, SymbolInspection, ValueUnavailableError
export CatalogEntry, catalog, has_visual_editor

end
