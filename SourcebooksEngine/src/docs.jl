const MAX_DOC_QUERY_CHARS = 200
const MAX_DOC_SUGGESTIONS = 10

"""
    is_doc_expression(expr)

Report whether a doc query may evaluate `expr`. Names, field access, indexing,
and type parameters pass. A function call or macro call fails the check, so a
cursor query never runs user code.
"""
is_doc_expression(::Symbol) = true
is_doc_expression(::QuoteNode) = true
is_doc_expression(::Number) = true
is_doc_expression(x) = x isa AbstractString
function is_doc_expression(x::Expr)
    x.head === :(.) || x.head === :curly || x.head === :ref || return false
    return all(is_doc_expression, x.args)
end

function doc_lookup_value(workspace::Module, expr)
    is_doc_expression(expr) || return nothing
    try
        return Base.invokelatest(Core.eval, workspace, expr)
    catch err
        err isa InterruptException && rethrow()
        return nothing
    end
end

"""
    doc_binding(workspace, expr)

Map a parsed doc query to the binding that owns its docstring. Return `nothing`
when the query names a value instead of a module member.
"""
function doc_binding(workspace::Module, expr)
    if expr isa Symbol
        return Base.Docs.Binding(workspace, expr)
    elseif expr isa GlobalRef
        return Base.Docs.Binding(expr.mod, expr.name)
    elseif expr isa Expr && expr.head === :(.)
        parent = doc_lookup_value(workspace, expr.args[1])
        parent isa Module || return nothing
        name = expr.args[2]
        name isa QuoteNode && (name = name.value)
        name isa Symbol || return nothing
        return Base.Docs.Binding(parent, name)
    end
    return nothing
end

function doc_has_docs(binding)
    return try
        Base.Docs.hasdoc(binding)
    catch err
        err isa InterruptException && rethrow()
        false
    end
end

function doc_binding_title(workspace::Module, binding)
    text = string(binding)
    prefix = string(workspace) * "."
    return startswith(text, prefix) ? text[(ncodeunits(prefix) + 1):end] : text
end

function doc_markdown(doc)
    doc isa Markdown.MD && return doc
    return Markdown.parse(repr(doc))
end

"""
    doc_html(workspace, doc)

Render a docstring to HTML. The workspace module name is removed, so a reader
sees the same name that a cell uses.
"""
function doc_html(workspace::Module, doc)
    html = sprint(show, MIME"text/html"(), doc_markdown(doc))
    prefix = string(workspace) * "."
    return replace(html, prefix => "")
end

function html_text(text::AbstractString)
    return replace(String(text),
        '&' => "&amp;",
        '<' => "&lt;",
        '>' => "&gt;",
        '"' => "&quot;",
        '\'' => "&#39;",
    )
end

function doc_target_reference(e)
    e isa Symbol && return e
    e isa Expr || return nothing
    if e.head in (:(=), :function, :->, :where, :call, :(::), :curly, :(<:))
        return isempty(e.args) ? nothing : doc_target_reference(e.args[1])
    elseif e.head === :.
        return length(e.args) == 2 && e.args[2] isa QuoteNode &&
            e.args[2].value isa Symbol ? e : nothing
    elseif e.head === :macro
        inner = isempty(e.args) ? nothing : doc_target_reference(e.args[1])
        return inner isa Symbol ? Symbol("@", inner) : nothing
    elseif e.head === :struct
        return length(e.args) >= 2 ? doc_target_reference(e.args[2]) : nothing
    elseif e.head === :abstract || e.head === :primitive
        return isempty(e.args) ? nothing : doc_target_reference(e.args[1])
    elseif e.head === :module
        return length(e.args) >= 2 ? doc_target_reference(e.args[2]) : nothing
    elseif e.head === :const || e.head === :global
        return isempty(e.args) ? nothing : doc_target_reference(e.args[1])
    end
    return nothing
end

function doc_macro_definition(expr)
    while expr isa Expr && (expr.head === :toplevel || expr.head === :block)
        inner = nothing
        for arg in expr.args
            arg isa LineNumberNode && continue
            inner === nothing || return nothing
            inner = arg
        end
        inner === nothing && return nothing
        expr = inner
    end
    Meta.isexpr(expr, :macrocall) || return nothing
    name = expr.args[1]
    is_doc_macro = name === GlobalRef(Core, Symbol("@doc")) ||
        name === GlobalRef(Base, Symbol("@doc")) ||
        name === Symbol("@doc") ||
        name == :(Core.var"@doc") ||
        name == :(Base.var"@doc")
    is_doc_macro || return nothing
    length(expr.args) >= 4 || return nothing
    return expr.args[end]
end

function doc_macro_target(expr)
    def = doc_macro_definition(expr)
    def === nothing && return nothing
    return doc_target_reference(def)
end

function doc_definition_is_function(def)
    def isa Expr || return false
    if def.head === :function || def.head === :macro
        return true
    elseif def.head === :(=) && length(def.args) == 2
        return is_function_signature(def.args[1])
    elseif def.head === :const && !isempty(def.args)
        return doc_definition_is_function(def.args[1])
    end
    return false
end

struct CellDocstring
    binding::Base.Docs.Binding
    doc::Any
end

"""
    doc_cellstring_for_expression(workspace, expr)

Return the docstring entry that a top-level function docstring expression
defines. Return `nothing` when the expression is not a function docstring or
has no docs.
"""
function doc_cellstring_for_expression(workspace::Module, expr)
    def = doc_macro_definition(expr)
    def === nothing && return nothing
    doc_definition_is_function(def) || return nothing
    target = doc_target_reference(def)
    target === nothing && return nothing
    binding = doc_binding(workspace, target)
    binding === nothing && return nothing
    doc_has_docs(binding) || return nothing

    signature = doc_definition_signature(workspace, def)
    signature === nothing && return nothing
    meta = Base.Docs.meta(workspace; autoinit=false)
    meta === nothing && return nothing
    multidoc = get(meta, binding, nothing)
    multidoc === nothing && return nothing
    doc = get(multidoc.docs, signature, nothing)
    doc === nothing && return nothing
    return CellDocstring(binding, doc)
end

"""
    doc_binding_output(docstring)

Render one documented function as a cell output card. The card holds the
binding title above the rendered doc HTML for that cell's docstring only.
"""
function doc_binding_output(value::CellDocstring)
    binding = value.binding
    doc = Base.invokelatest(Base.Docs.parsedoc, value.doc)
    title = doc_binding_title(binding.mod, binding)
    body = doc_html(binding.mod, doc)
    markup = "<div class=\"sb-docs-binding\"><span class=\"sb-docs-binding-title\">" *
        html_text(title) * "</span>" * body * "</div>"
    return Dict("mime" => "text/html", "body" => markup, "docstring" => true)
end

function doc_definition_signature(workspace::Module, def)
    signature = try
        Base.Docs.signature(def)
    catch err
        err isa InterruptException && rethrow()
        return nothing
    end
    return try
        Base.invokelatest(Core.eval, workspace, signature)
    catch err
        err isa InterruptException && rethrow()
        nothing
    end
end

"""
    clear_cell_docstring!(workspace, code)

Remove the docstring entry that a cell's code registered. Julia warns when a
docstring replaces an existing entry; callers clear the old entry before they
rerun the cell, as Pluto does when it deletes a cell's method docs.
"""
function clear_cell_docstring!(workspace::Module, code::AbstractString)
    expr = try
        Meta.parseall(String(code))
    catch err
        err isa InterruptException && rethrow()
        return nothing
    end
    target = doc_macro_target(expr)
    target === nothing && return nothing
    binding = doc_binding(workspace, target)
    binding === nothing && return nothing
    meta = Base.Docs.meta(workspace; autoinit=false)
    meta === nothing && return nothing
    multidoc = get(meta, binding, nothing)
    multidoc === nothing && return nothing

    signature = doc_definition_signature(workspace, doc_macro_definition(expr))
    if signature !== nothing && haskey(multidoc.docs, signature)
        pop!(multidoc.docs, signature)
        filter!(item -> item != signature, multidoc.order)
    end
    isempty(multidoc.docs) && delete!(meta, binding)
    return nothing
end

function clear_cell_docstrings!(workspace::Module,
    cells::AbstractDict{UUID,Cell}, affected::AbstractSet{UUID},
)
    Base.invokelatest() do
        for id in affected
            cell = get(cells, id, nothing)
            cell === nothing && continue
            clear_cell_docstring!(workspace, cell.code)
        end
    end
    return nothing
end

function doc_keyword(query::AbstractString)
    occursin(r"^[A-Za-z_][A-Za-z_0-9]*$", query) || return nothing
    return get(Base.Docs.keywords, Symbol(query), nothing)
end

"""
    doc_suggestions(workspace, query)

Return up to [`MAX_DOC_SUGGESTIONS`](@ref) names that resemble a query with no
match. Workspace bindings, public `Base` names, and Julia keywords are eligible.
"""
function doc_suggestions(workspace::Module, query::AbstractString)
    candidates = Set{String}()
    for name in names(workspace; all=true)
        text = string(name)
        startswith(text, "#") || push!(candidates, text)
    end
    for name in names(Base; all=false)
        push!(candidates, string(name))
    end
    for name in keys(Base.Docs.keywords)
        push!(candidates, string(name))
    end

    scored = Tuple{Float64,String}[]
    for candidate in candidates
        score = try
            REPL.fuzzyscore(query, candidate)
        catch err
            err isa InterruptException && rethrow()
            -1
        end
        score < 0 && continue
        push!(scored, (score, candidate))
    end
    sort!(scored; by=item -> (-item[1], item[2]))
    return String[item[2] for item in Iterators.take(scored, MAX_DOC_SUGGESTIONS)]
end

"""
    docs_payload(workspace, query)

Build the reply for one doc lookup. The result holds the query, the resolved
title, an HTML body or `nothing`, and name suggestions for an unknown name.
"""
function docs_payload(workspace::Module, query::AbstractString)
    text = strip(query)
    result = Dict{String,Any}(
        "query" => String(text),
        "title" => "",
        "body" => nothing,
        "suggestions" => String[],
    )
    isempty(text) && return result
    length(text) <= MAX_DOC_QUERY_CHARS ||
        throw(ArgumentError("The docs query is too long."))

    keyword_doc = doc_keyword(text)
    if keyword_doc !== nothing
        result["title"] = String(text)
        result["body"] = doc_html(workspace, Base.Docs.parsedoc(keyword_doc))
        return result
    end

    expr = Meta.parse(text; raise=false, depwarn=false)
    binding = doc_binding(workspace, expr)
    if binding !== nothing && doc_has_docs(binding)
        result["title"] = doc_binding_title(workspace, binding)
        result["body"] = doc_html(workspace, Base.Docs.doc(binding))
        return result
    elseif binding !== nothing && Base.Docs.defined(binding)
        # The name resolves, so a suggestion list would only add noise.
        result["title"] = doc_binding_title(workspace, binding)
        return result
    end

    result["suggestions"] = doc_suggestions(workspace, text)
    return result
end
