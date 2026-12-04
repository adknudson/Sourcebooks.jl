"""
    load_project(root) -> (module, graph)

Load `src/project.jl` under `root` in a fresh module and return that module and
the validated graph. The module gets an `include` function that resolves paths
against the file that calls it. The entry file must return a vector of
declarations. The loader does not read input files or call decoders or
transforms.
"""
function load_project(root::AbstractString)
    root = abspath(root)
    entry = joinpath(root, "src", "project.jl")
    mod = Module(gensym(:SourcebooksProject))
    # The module needs its own include. Base.include resolves a relative path
    # against the source file that is being evaluated.
    Core.eval(mod, :(include(path) = Base.include($mod, path)))
    declarations = Base.include(mod, entry)
    return mod, build_graph(declarations)
end
