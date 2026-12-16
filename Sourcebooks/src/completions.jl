const MAX_COMPLETION_RESULTS = 500

# Include and eval are workspace plumbing, not values that a workbook author
# should complete. Generated names leak the evaluator internals.
const HIDDEN_COMPLETION_NAMES = ("include", "eval", "_SourcebooksMarkdown")

"""
    completion_symbol(name)

Turn a completion name into the binding symbol. String macros appear as
`raw"` and map back to `@raw_str`.
"""
function completion_symbol(name::AbstractString)
    endswith(name, "\"") || return Symbol(name)
    return Symbol("@$(name[1:end-1])_str")
end

function completion_value(c::REPL.REPLCompletions.ModuleCompletion)
    symbol = completion_symbol(c.mod)
    return try
        isdefined(c.parent, symbol) ? getfield(c.parent, symbol) : nothing
    catch
        nothing
    end
end

function completion_source_module(c::REPL.REPLCompletions.ModuleCompletion)
    symbol = completion_symbol(c.mod)
    return try
        # Imported names resolve to the module that owns them, so Base names do
        # not look like workbook bindings.
        isdefined(c.parent, symbol) ? which(c.parent, symbol) : c.parent
    catch
        c.parent
    end
end

function within_workspace(workspace::Module, candidate::Module)
    candidate === workspace && return true
    current = candidate
    parent = parentmodule(current)
    while parent !== current
        parent === workspace && return true
        current = parent
        parent = parentmodule(current)
    end
    return false
end

function completion_from_notebook(c::REPL.REPLCompletions.ModuleCompletion, workspace::Module)
    c.mod in HIDDEN_COMPLETION_NAMES && return false
    startswith(c.mod, "#") && return false
    return within_workspace(workspace, completion_source_module(c))
end
completion_from_notebook(::REPL.REPLCompletions.Completion, ::Module) = false

function completion_exported(c::REPL.REPLCompletions.ModuleCompletion)
    return try
        Base.ispublic(completion_source_module(c), completion_symbol(c.mod))
    catch
        true
    end
end
completion_exported(::REPL.REPLCompletions.Completion) = true

function completion_label(c::REPL.REPLCompletions.ModuleCompletion)
    return c.mod
end
completion_label(c::REPL.REPLCompletions.KeywordCompletion) = c.keyword
completion_label(c::REPL.REPLCompletions.KeywordArgumentCompletion) = c.kwarg
completion_label(c::REPL.REPLCompletions.TextCompletion) = c.text
completion_label(c::REPL.REPLCompletions.PathCompletion) = c.path
completion_label(c::REPL.REPLCompletions.PackageCompletion) = c.package
completion_label(c::REPL.REPLCompletions.BslashCompletion) = c.completion
completion_label(c::REPL.REPLCompletions.ShellCompletion) = c.text
completion_label(c::REPL.REPLCompletions.Completion) =
    REPL.REPLCompletions.completion_text(c)

function completion_insert(c::REPL.REPLCompletions.Completion)
    return try
        REPL.REPLCompletions.named_completion(c).completion
    catch
        completion_label(c)
    end
end

function completion_kind(c::REPL.REPLCompletions.ModuleCompletion)
    value = completion_value(c)
    value isa Module && return "module"
    value isa Function && return "function"
    (value isa DataType || value isa UnionAll) && return "type"
    return "text"
end
completion_kind(::REPL.REPLCompletions.FieldCompletion) = "field"
completion_kind(::REPL.REPLCompletions.PropertyCompletion) = "property"
completion_kind(::REPL.REPLCompletions.DictCompletion) = "dict"
completion_kind(::REPL.REPLCompletions.PathCompletion) = "path"
completion_kind(::REPL.REPLCompletions.KeywordCompletion) = "keyword"
completion_kind(::REPL.REPLCompletions.KeywordArgumentCompletion) = "keyword_argument"
completion_kind(::REPL.REPLCompletions.MethodCompletion) = "function"
completion_kind(::REPL.REPLCompletions.BslashCompletion) = "bslash"
completion_kind(::REPL.REPLCompletions.TextCompletion) = "text"
completion_kind(::REPL.REPLCompletions.PackageCompletion) = "text"
completion_kind(::REPL.REPLCompletions.ShellCompletion) = "text"
completion_kind(::REPL.REPLCompletions.Completion) = "unknown"

function completion_detail(c::REPL.REPLCompletions.ModuleCompletion)
    value = completion_value(c)
    value === nothing && return ""
    value isa Module && return "Module"
    value isa Function && return "Function"
    (value isa DataType || value isa UnionAll) && return "Type"
    return string(nameof(typeof(value)))
end
completion_detail(::REPL.REPLCompletions.Completion) = ""

function hidden_completion(c::REPL.REPLCompletions.ModuleCompletion, workspace::Module)
    c.mod in HIDDEN_COMPLETION_NAMES && return true
    startswith(c.mod, "#") && return true
    return c.mod == string(nameof(workspace))
end
hidden_completion(::REPL.REPLCompletions.Completion, ::Module) = false

function completion_sort_key(item::AbstractDict)
    label = item["label"]
    first_char = isempty(label) ? ' ' : first(label)
    char_class = islowercase(first_char) ? 1 : isuppercase(first_char) ? 2 : 3
    return (
        char_class,
        item["exported"] ? 0 : 1,
        item["from_notebook"] ? 0 : 1,
        lowercase(label),
        label,
    )
end

"""
    completion_items(results, workspace)

Map Julia completions to editor items and sort them. The order puts lowercase
names first, then exported names, then workbook bindings, then alphabetical.
"""
function completion_items(results, workspace::Module)
    items = Dict{String,Any}[]
    seen = Set{String}()
    for result in results
        hidden_completion(result, workspace) && continue
        label = completion_label(result)
        isempty(label) && continue
        label in seen && continue
        push!(seen, label)
        push!(items, Dict{String,Any}(
            "label" => label,
            "insert" => completion_insert(result),
            "kind" => completion_kind(result),
            "detail" => completion_detail(result),
            "from_notebook" => completion_from_notebook(result, workspace),
            "exported" => completion_exported(result),
        ))
    end
    sort!(items; by=completion_sort_key)
    return items
end

"""
    is_operator_name(label)

Report whether a completion label names a Julia operator. `Meta.isoperator`
excludes function names and macros, so the operator view stays small.
"""
function is_operator_name(label::AbstractString)
    symbol = try
        Symbol(label)
    catch
        return false
    end
    return try
        Meta.isoperator(symbol)
    catch
        false
    end
end

function completion_cursor(text::String, offset::Integer)
    offset < 0 && throw(ArgumentError("The cursor position must not be negative."))
    offset == 0 && return 0
    # A browser offset counts UTF-16 units, so an astral character can push it
    # past the character count. Complete at the last character instead.
    offset = min(offset, length(text))
    return nextind(text, 0, offset)
end

function char_offset_before(text::String, index::Int)
    index <= firstindex(text) && return 0
    return length(SubString(text, firstindex(text), prevind(text, index)))
end

const PATH_COMPLETION_STRING = r"\"([^\"\\\n]+)$"

function path_completion_match(text::String, pos::Int)
    pos == 0 && return nothing
    prefix = String(SubString(text, firstindex(text), pos))
    return match(PATH_COMPLETION_STRING, prefix)
end

function path_completion_results(query::String, root::AbstractString)
    anchored = !(startswith(query, "~") || isabspath(query))
    full = anchored ? joinpath(root, query) : query
    # Keep the trailing separator: complete_path uses it to decide whether the
    # last component is a directory prefix or a complete name.
    endswith(query, "/") && !endswith(full, "/") && (full *= "/")

    results, success = REPL.REPLCompletions.complete_path_string(full; string_escape=true)
    success || return nothing

    prefix = anchored ? joinpath(root, "") : ""
    items = String[]
    for result in results
        path = result.path
        if anchored && startswith(path, prefix)
            path = replace(path, prefix => ""; count=1)
        end
        push!(items, path)
    end
    return items
end

"""
    completions_payload(code, offset, workspace, root; operators=false)

Return the completion result for a cursor at the zero-based character offset
`offset`. The payload has a zero-based `start` and a `stop` bound for the text
that a completion replaces. With `operators`, keep only Julia operator names.
"""
function completions_payload(code::AbstractString, offset::Integer,
    workspace::Module, root::AbstractString; operators::Bool=false,
)
    text = String(code)
    offset < 0 && throw(ArgumentError("The cursor position must not be negative."))
    offset = min(offset, length(text))
    pos = completion_cursor(text, offset)
    path_match = path_completion_match(text, pos)
    if path_match !== nothing
        paths = path_completion_results(String(path_match.captures[1]), root)
        if paths !== nothing
            items = [Dict{String,Any}(
                "label" => path,
                "insert" => path,
                "kind" => "path",
                "detail" => "",
                "from_notebook" => false,
                "exported" => true,
            ) for path in paths]
            start = char_offset_before(text, path_match.offset) + 1
            return Dict{String,Any}(
                "start" => start,
                "stop" => offset,
                "items" => items,
                "too_long" => false,
            )
        end
    end

    results, loc, _ = Base.invokelatest(
        REPL.REPLCompletions.completions, text, pos, workspace,
    )
    items = completion_items(results, workspace)
    if operators
        # Filter before the result cap, so operators never fall past the cut.
        filter!(item -> is_operator_name(item["label"]), items)
    end
    too_long = length(items) > MAX_COMPLETION_RESULTS
    too_long && (items = items[1:MAX_COMPLETION_RESULTS])
    start = loc === nothing ? 0 : char_offset_before(text, loc.start)
    return Dict{String,Any}(
        "start" => start,
        "stop" => offset,
        "items" => items,
        "too_long" => too_long,
    )
end
