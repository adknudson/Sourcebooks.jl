"""
    Graph

The validated project graph. `declarations` holds every node in topological
order. `positions` maps each name to its index in that order. `dependencies`
holds the indices each node reads, and `dependents` holds the reverse edges.
"""
struct Graph
    declarations::Vector{AbstractDeclaration}
    positions::Dict{Symbol,Int}
    dependencies::Vector{Vector{Int}}
    dependents::Vector{Vector{Int}}
end

"""
    GraphError

A declaration set that cannot form a graph. The message names the offending
declarations and their source locations.
"""
struct GraphError <: Exception
    message::String
end

Base.showerror(io::IO, err::GraphError) = print(io, err.message)

location(decl::AbstractDeclaration) = string(decl.at[1], ":", decl.at[2])

"""
    build_graph(declarations) -> Graph

Validate a complete set of declarations and return the graph in topological
order. The function rejects duplicate names, duplicate input paths, unknown
dependencies, and cycles. It does not call a decoder or a transform.
"""
function build_graph(declarations)
    decls = collect(AbstractDeclaration, declarations)
    count = length(decls)

    positions = Dict{Symbol,Int}()
    for (i, decl) in enumerate(decls)
        if haskey(positions, decl.name)
            first_decl = decls[positions[decl.name]]
            throw(GraphError(string(
                "duplicate declaration name ", repr(decl.name),
                " at ", location(first_decl), " and ", location(decl))))
        end
        positions[decl.name] = i
    end

    paths = Dict{String,Int}()
    for (i, decl) in enumerate(decls)
        decl isa InputDeclaration || continue
        path = normpath(decl.path)
        if haskey(paths, path)
            first_decl = decls[paths[path]]
            throw(GraphError(string(
                "duplicate input path ", repr(path), ": ",
                repr(first_decl.name), " at ", location(first_decl),
                " and ", repr(decl.name), " at ", location(decl))))
        end
        paths[path] = i
    end

    dependencies = [Int[] for _ in 1:count]
    dependents = [Int[] for _ in 1:count]
    for (i, decl) in enumerate(decls)
        decl isa CalcDeclaration || continue
        for name in decl.deps
            j = get(positions, name, 0)
            if j == 0
                throw(GraphError(string(
                    "calculation ", repr(decl.name), " at ", location(decl),
                    " depends on unknown name ", repr(name))))
            end
            push!(dependencies[i], j)
        end
    end
    for i in 1:count
        for j in dependencies[i]
            push!(dependents[j], i)
        end
    end

    indegree = [length(dependencies[i]) for i in 1:count]
    queue = [i for i in 1:count if indegree[i] == 0]
    order = Int[]
    head = 1
    while head <= length(queue)
        i = queue[head]
        head += 1
        push!(order, i)
        for j in dependents[i]
            indegree[j] -= 1
            indegree[j] == 0 && push!(queue, j)
        end
    end

    if length(order) < count
        start = findfirst(i -> indegree[i] > 0, 1:count)
        # A residual indegree marks a node in a cycle or downstream of one.
        cycle = find_cycle(start, dependencies, indegree)
        parts = [string(repr(decls[i].name), " at ", location(decls[i])) for i in cycle]
        throw(GraphError(string(
            "dependency cycle: ", join(parts, " -> "),
            " -> ", repr(decls[cycle[1]].name))))
    end

    remap = Dict(old => new for (new, old) in enumerate(order))
    ordered = AbstractDeclaration[decls[i] for i in order]
    sorted_dependencies = [Int[remap[j] for j in dependencies[i]] for i in order]
    sorted_dependents = [Int[remap[j] for j in dependents[i]] for i in order]
    sorted_positions = Dict(decl.name => i for (i, decl) in enumerate(ordered))

    return Graph(ordered, sorted_positions, sorted_dependencies, sorted_dependents)
end

function find_cycle(start::Int, dependencies::Vector{Vector{Int}}, indegree::Vector{Int})
    path = Int[]
    seen = Dict{Int,Int}()
    node = start
    while !haskey(seen, node)
        seen[node] = length(path) + 1
        push!(path, node)
        next = 0
        for dependency in dependencies[node]
            if indegree[dependency] > 0
                next = dependency
                break
            end
        end
        next == 0 && break
        node = next
    end
    return path[seen[node]:end]
end
