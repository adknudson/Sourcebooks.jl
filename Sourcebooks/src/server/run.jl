"""
    open_browser(url)

Open one URL in the default browser. A missing browser command only warns,
because the server still works.
"""
function open_browser(url::AbstractString)
    try
        if Sys.iswindows()
            escaped = replace(String(url), "'" => "''")
            Base.run(`powershell.exe -NoProfile -Command "Start-Process '$escaped'"`; wait=false)
        elseif Sys.isapple()
            Base.run(`open $url`; wait=false)
        else
            Base.run(pipeline(`xdg-open $url`; stdin=devnull, stdout=devnull, stderr=devnull); wait=false)
        end
    catch err
        @warn "Could not open the default browser. Open the URL by hand." url exception=err
    end
    return nothing
end

"""
    resolve_options(; host=nothing, port=nothing, port_hint=nothing,
        launch_browser=nothing, recent_limit=nothing,
        config_path=default_config_path())

Load the config file and apply the `run` keyword overrides. A keyword that is
`nothing` keeps the config value, and the config value wins over the default.
"""
function resolve_options(;
    host::Union{Nothing,AbstractString}=nothing,
    port::Union{Nothing,Integer}=nothing,
    port_hint::Union{Nothing,Integer}=nothing,
    launch_browser::Union{Nothing,Bool}=nothing,
    recent_limit::Union{Nothing,Integer}=nothing,
    config_path::AbstractString=default_config_path(),
)
    options = load_options(config_path)
    return SourcebooksOptions(;
        host=host === nothing ? options.host : String(host),
        port=port === nothing ? options.port : Int(port),
        port_hint=port_hint === nothing ? options.port_hint : Int(port_hint),
        launch_browser=launch_browser === nothing ? options.launch_browser : Bool(launch_browser),
        recent_limit=recent_limit === nothing ? options.recent_limit : Int(recent_limit),
        theme=options.theme,
    )
end

"""
    run(; host=nothing, port=nothing, port_hint=nothing, launch_browser=nothing,
        recent_limit=nothing, token=random_token(),
        config_path=default_config_path(), frontend_dir=default_frontend_dir())

Start the Sourcebooks launcher and serve it until the user stops Julia. Options
load from `config_path` (see `default_config_path`). A keyword overrides the
config file, and the config file overrides the defaults.

`host` is the listen address. `port` is an exact port. `port_hint` is the first
port to try when `port` is `nothing`. `launch_browser` opens the default
browser. `recent_limit` caps the recent projects list.

The function prints the local URL, opens the default browser, and returns after
the server closes. Press `Ctrl+C` in the Julia session to stop the server.
"""
function run(;
    host::Union{Nothing,AbstractString}=nothing,
    port::Union{Nothing,Integer}=nothing,
    port_hint::Union{Nothing,Integer}=nothing,
    launch_browser::Union{Nothing,Bool}=nothing,
    recent_limit::Union{Nothing,Integer}=nothing,
    token::AbstractString=random_token(),
    config_path::AbstractString=default_config_path(),
    frontend_dir::AbstractString=default_frontend_dir(),
)
    options = resolve_options(; host, port, port_hint, launch_browser, recent_limit, config_path)
    state = start_server(; options, token, config_path, frontend_dir)
    url = server_url(state)
    println("Sourcebooks is running at $url")
    options.launch_browser && open_browser(url)

    try
        wait(state.http)
    catch err
        err isa InterruptException || rethrow()
    finally
        stop_server!(state)
    end
    return state
end
