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
    run(; host="127.0.0.1", port=nothing, port_hint=1234, launch_browser=true,
        token=random_token(), config_path=default_config_path(),
        frontend_dir=default_frontend_dir())

Start the Sourcebooks launcher and serve it until the user stops Julia. When
`port` is `nothing`, the server picks the first free port starting at
`port_hint`. The function prints the local URL, opens the default browser, and
returns after the server closes.

Press `Ctrl+C` in the Julia session to stop the server.
"""
function run(;
    host::AbstractString="127.0.0.1",
    port::Union{Nothing,Integer}=nothing,
    port_hint::Integer=1234,
    launch_browser::Bool=true,
    token::AbstractString=random_token(),
    config_path::AbstractString=default_config_path(),
    frontend_dir::AbstractString=default_frontend_dir(),
)
    state = start_server(; host, port, port_hint, token, config_path, frontend_dir)
    url = server_url(state)
    println("Sourcebooks is running at $url")
    launch_browser && open_browser(url)

    try
        wait(state.http)
    catch err
        err isa InterruptException || rethrow()
    finally
        stop_server!(state)
    end
    return state
end
