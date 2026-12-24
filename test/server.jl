# Test items for the server area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=server julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'

@testsnippet ServerSetup begin
    using Base64
    using Dates
    using HTTP
    using TOML
    using UUIDs
    using Malt
    using Sourcebooks
    import Markdown
    import MsgPack
    import Tables

    const SERVER_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")
    const SERVER_FRONTEND_ROOT = joinpath(@__DIR__, "..", "frontend")
    const SERVER_TOKEN = "test-token-123"

    function copy_server_example()
        root = mktempdir()
        for entry in readdir(SERVER_EXAMPLE_ROOT)
            cp(joinpath(SERVER_EXAMPLE_ROOT, entry), joinpath(root, entry); force=true)
        end
        return root
    end

    auth_headers(token::AbstractString=SERVER_TOKEN) = ["Authorization" => "Bearer $token"]
    cookie_headers(token::AbstractString=SERVER_TOKEN) = ["Cookie" => "sourcebooks_token=$token"]
    response_text(response) = String(response.body)
    response_msgpack(response) = Sourcebooks.unpack_msgpack(response.body)

    function server_get(url, token=SERVER_TOKEN; headers=auth_headers(token))
        return HTTP.get(url; headers=headers, status_exception=false)
    end

    function server_post(url, token, payload=Dict{String,Any}())
        headers = vcat(auth_headers(token), ["Content-Type" => "application/msgpack"])
        return HTTP.request("POST", url;
            headers=headers,
            body=Sourcebooks.pack_msgpack(payload),
            status_exception=false,
        )
    end

    function start_test_server()
        config = joinpath(mktempdir(), "config.toml")
        state = Sourcebooks.start_server(;
            options=Sourcebooks.SourcebooksOptions(host="127.0.0.1", port=0),
            token=SERVER_TOKEN,
            config_path=config,
            frontend_dir=SERVER_FRONTEND_ROOT,
        )
        return state, config
    end

    function open_active_session!(state, root)
        id, running = Sourcebooks.open_session!(state, root)
        Sourcebooks.start_session!(state, id, running)
        Sourcebooks.wait_for_session_ready(running) === :ready ||
            error("Session did not reach ready.")
        return id, running
    end

    function ws_start_and_wait_ready(ws, session_id)
        request_id = string(uuid4())
        HTTP.WebSockets.send(ws, Sourcebooks.pack_msgpack(Dict(
            "type" => "start_project",
            "request_id" => request_id,
            "session_id" => String(session_id),
        )))
        ack_seen = false
        ready_seen = false
        for _ in 1:300
            message = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            get(message, "request_id", nothing) == request_id && (ack_seen = true)
            session = get(message, "session", nothing)
            if session !== nothing &&
               get(session, "runner_status", nothing) == "ready"
                ready_seen = true
            end
            ack_seen && ready_seen && return
        end
        error("Session did not reach ready after start_project.")
    end

    struct ServerHTMLPreview end
    Base.show(io::IO, ::MIME"text/html", ::ServerHTMLPreview) = print(io, "<strong>rich</strong>")
    Base.show(io::IO, ::MIME"image/svg+xml", ::ServerHTMLPreview) = print(io, "<svg/>")

    struct ServerImagePreview
        bytes::Int
    end
    Base.show(io::IO, ::MIME"image/png", image::ServerImagePreview) = write(io, zeros(UInt8, image.bytes))

    struct ServerMarkdownPreview end
    Base.show(io::IO, ::MIME"text/markdown", ::ServerMarkdownPreview) = print(io, "**bold**")
    Base.show(io::IO, ::MIME"text/html", ::ServerMarkdownPreview) = error("no HTML available")

    struct ServerPlainPreview end
    Base.show(io::IO, ::MIME"text/plain", ::ServerPlainPreview) = print(io, "x", repeat("α", 9_000))

    struct ServerBrokenPreview end
    Base.show(::IO, ::MIME"text/plain", ::ServerBrokenPreview) = error("Cannot format preview")

    struct ServerSVGPreview end
    Base.show(io::IO, ::MIME"image/svg+xml", ::ServerSVGPreview) = print(io, "<svg/>")
    Base.show(io::IO, ::MIME"image/png", ::ServerSVGPreview) = write(io, zeros(UInt8, 3))

    struct ReportSVGFigure end
    Base.show(io::IO, ::MIME"image/svg+xml", ::ReportSVGFigure) = print(io, "<svg/>")
    Base.show(io::IO, ::MIME"text/html", ::ReportSVGFigure) = print(io, "<div>html figure</div>")

    struct ReportHugeSVG end
    Base.show(io::IO, ::MIME"image/svg+xml", ::ReportHugeSVG) =
        print(io, repeat("x", Sourcebooks.MAX_REPORT_OUTPUT_BYTES + 1))
    Base.show(io::IO, ::ReportHugeSVG) = print(io, "plain figure fallback")

    struct ReportHugeHTML end
    Base.show(io::IO, ::MIME"text/html", ::ReportHugeHTML) =
        print(io, repeat("x", Sourcebooks.MAX_REPORT_OUTPUT_BYTES + 1))

    struct ReportStyledTable end
    Tables.istable(::Type{ReportStyledTable}) = true
    Tables.rowaccess(::Type{ReportStyledTable}) = true
    Tables.rows(::ReportStyledTable) = [(value = 1,)]
    Base.show(io::IO, ::MIME"text/html", ::ReportStyledTable) =
        print(io, "<table><tr><td>styled</td></tr></table>")

    struct ServerPlainStruct
        x::Int
    end

    function ws_receive_until(ws, predicate; limit::Int=20)
        for _ in 1:limit
            message = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            predicate(message) && return message
        end
        error("Did not receive matching WebSocket message within $limit frames.")
    end

    function ws_send_action(ws, type::AbstractString, payload::AbstractDict=Dict{String,Any}();
        request_id::String=string(uuid4()),
        session_id::Union{Nothing,AbstractString}=nothing,
    )
        message = Dict{String,Any}("type" => String(type), "request_id" => request_id)
        session_id === nothing || (message["session_id"] = String(session_id))
        for (k, v) in payload
            message[String(k)] = v
        end
        HTTP.WebSockets.send(ws, Sourcebooks.pack_msgpack(message))
        return ws_receive_until(ws, msg -> get(msg, "request_id", nothing) == request_id)
    end

end

@testitem "server: trailing semicolon output suppression" tags=[:server, :slow] setup=[ServerSetup] begin
    @test Sourcebooks.suppresses_output("x = 1;")
    @test Sourcebooks.suppresses_output("x = 1; # keep the binding")
    @test Sourcebooks.suppresses_output("function f()\n    return 1\nend;")
    @test !Sourcebooks.suppresses_output("x = 1")
    @test !Sourcebooks.suppresses_output("")
end

@testitem "server: rich and bounded cell output" tags=[:server, :slow] setup=[ServerSetup] begin
    render = Sourcebooks.render_cell_output
    @test render(nothing) === nothing
    @test render(ServerHTMLPreview())["body"] == "<strong>rich</strong>"
    @test render(ServerSVGPreview())["body"] == "data:image/svg+xml;base64,PHN2Zy8+"
    @test render(ServerImagePreview(3))["body"] == "data:image/png;base64,AAAA"
    oversized_image = render(ServerImagePreview(6_100))
    @test oversized_image["mime"] == "text/plain"
    @test oversized_image["truncated"]
    @test occursin("<strong>bold</strong>", render(ServerMarkdownPreview())["body"])
    @test occursin("<strong>bold</strong>", render(Markdown.parse("**bold**"))["body"])
    inline_math = render(Markdown.parse("inline \$x^2\$ math"))
    @test inline_math["mime"] == "text/html"
    @test occursin("<span class=\"tex\">\$x^2\$</span>", inline_math["body"])
    block_math = render(Markdown.parse("\$\$x^2\$\$"))
    @test block_math["mime"] == "text/html"
    @test occursin("<p class=\"tex\">\$\$x^2\$\$</p>", block_math["body"])
    @test render(ServerBrokenPreview())["body"] == "Error showing value: Cannot format preview"

    vector = render([1, 2, 3])
    @test vector["mime"] == "application/vnd.sourcebooks.tree"
    @test vector["body"]["type"] == "Array"
    @test vector["body"]["prefix"] == "Int64"
    @test vector["body"]["prefix_short"] == ""
    @test vector["body"]["elements"][1] == Any[1, Dict("mime" => "text/plain", "body" => "1")]
    nested = render([[1, 2], [3]])
    @test nested["body"]["prefix"] == "Vector{Int64}"
    @test nested["body"]["elements"][1][2]["mime"] == "application/vnd.sourcebooks.tree"
    @test nested["body"]["elements"][1][2]["body"]["type"] == "Array"
    @test render((1, :a))["body"]["type"] == "Tuple"
    @test render((a=1, b=2))["body"]["type"] == "NamedTuple"
    @test render(Set([1]))["body"]["type"] == "Set"
    @test render(1 => 2)["body"]["type"] == "Pair"
    @test render(Dict(:a => 5))["body"]["type"] == "Dict"
    @test render(ServerPlainStruct(1))["body"]["type"] == "Struct"
    @test render(1:3)["mime"] == "text/plain"
    @test render([1 2; 3 4])["mime"] == "text/plain"

    limited = render(collect(1:40))["body"]
    @test length(limited["elements"]) == Sourcebooks.TREE_DISPLAY_LIMIT + 1
    @test last(limited["elements"]) == "more"
    cyclic = Any[]
    push!(cyclic, cyclic)
    @test render(cyclic)["body"]["elements"][1][2]["body"]["type"] == "circular"

    long_text = render(ServerPlainPreview())
    @test long_text["truncated"]
    @test isvalid(long_text["body"])
    @test ncodeunits(long_text["body"]) <= 8_000

    table = (name=["<entry>"], count=[2])
    @test render(table)["body"]["columns"] == ["name", "count"]
    @test render(table)["body"]["rows"] == [["<entry>", "2"]]
    @test render((name=String[],))["body"]["columns"] == ["name"]
    wide_table = NamedTuple{ntuple(i -> Symbol("column", i), 20)}(ntuple(_ -> [repeat("x", 500)], 20))
    wide_preview = render(wide_table)["body"]
    @test wide_preview["columns_truncated"]
    @test length(only(wide_preview["rows"])) == length(wide_preview["columns"]) == 8
    @test endswith(first(only(wide_preview["rows"])), "…")
end

@testitem "server: report output prefers rich MIME and uses report limits" tags=[:server, :fast] setup=[ServerSetup] begin
    render = Sourcebooks.render_cell_output

    figure = render(ReportSVGFigure(); mode=:report)
    @test figure["mime"] == "image/svg+xml"
    @test !haskey(figure, "report_error")

    styled_preview = render(ReportStyledTable())
    @test styled_preview["mime"] == Sourcebooks.TABLE_MIME
    styled_report = render(ReportStyledTable(); mode=:report)
    @test styled_report["mime"] == "text/html"
    @test occursin("styled", styled_report["body"])

    huge_svg = render(ReportHugeSVG(); mode=:report)
    @test huge_svg["report_error"]
    @test occursin("too large", huge_svg["body"])
    @test !occursin("plain figure fallback", huge_svg["body"])
    huge_html = render(ReportHugeHTML(); mode=:report)
    @test huge_html["report_error"]
    @test occursin("text/html", huge_html["body"])

    @test !render(ServerPlainPreview(); mode=:report)["truncated"]
    @test occursin("<strong>bold</strong>",
        render(ServerMarkdownPreview(); mode=:report)["body"])
    @test_throws ArgumentError render(1; mode=:unknown)

    wide_table = NamedTuple{ntuple(i -> Symbol("column", i), 20)}(
        ntuple(_ -> [repeat("x", 500)], 20))
    report_table = render(wide_table; mode=:report)
    @test report_table["mime"] == Sourcebooks.TABLE_MIME
    @test !report_table["body"]["columns_truncated"]
    @test length(report_table["body"]["columns"]) == 20
    @test length(first(report_table["body"]["rows"])) == 20
    @test first(only(report_table["body"]["rows"])) == repeat("x", 500)

    long_table = (value = collect(1:(Sourcebooks.REPORT_TABLE_ROWS + 1)),)
    long_report = render(long_table; mode=:report)
    @test length(long_report["body"]["rows"]) == Sourcebooks.REPORT_TABLE_ROWS
    @test long_report["body"]["has_more"]
end

@testitem "server: server options" tags=[:server, :slow] setup=[ServerSetup] begin
    root = mktempdir()
    config = joinpath(root, "config.toml")

    same_options(left, right) =
        left.host == right.host &&
        left.port == right.port &&
        left.port_hint == right.port_hint &&
        left.launch_browser == right.launch_browser &&
        left.recent_limit == right.recent_limit &&
        left.theme == right.theme

    defaults = Sourcebooks.SourcebooksOptions()
    @test same_options(Sourcebooks.load_options(config), defaults)

    write(config, """
    host = "0.0.0.0"
    port = 5678
    port_hint = 4321
    launch_browser = false
    recent_limit = 5
    theme = "dark"
    unknown = "keep"
    """)
    options = Sourcebooks.load_options(config)
    @test options.host == "0.0.0.0"
    @test options.port == 5678
    @test options.port_hint == 4321
    @test !options.launch_browser
    @test options.recent_limit == 5
    @test options.theme == "dark"

    resolved = Sourcebooks.resolve_options(;
        host="127.0.0.1",
        port=6000,
        port_hint=7000,
        launch_browser=true,
        recent_limit=10,
        config_path=config,
    )
    @test resolved.host == "127.0.0.1"
    @test resolved.port == 6000
    @test resolved.port_hint == 7000
    @test resolved.launch_browser
    @test resolved.recent_limit == 10
    @test resolved.theme == "dark"

    # An invalid value falls back to its default and names the file and key.
    write(config, """
    host = 123
    port = "nope"
    port_hint = -1
    launch_browser = "yes"
    recent_limit = 0
    """)
    fallback = @test_logs (:warn, r"`host`") (:warn, r"`port`") (:warn, r"`port_hint`") (:warn, r"`launch_browser`") (:warn, r"`recent_limit`") begin
        Sourcebooks.load_options(config)
    end
    @test same_options(fallback, defaults)

    write(config, "port = true\nport_hint = false\nrecent_limit = true\n")
    fallback = @test_logs (:warn, r"`port`") (:warn, r"`port_hint`") (:warn, r"`recent_limit`") begin
        Sourcebooks.load_options(config)
    end
    @test same_options(fallback, defaults)

    # A malformed file falls back to the defaults.
    write(config, "[[[")
    malformed = @test_logs (:warn, r"Could not read") begin
        Sourcebooks.load_options(config)
    end
    @test same_options(malformed, defaults)

    # Options and recent entries share one file without clobbering each other.
    write(config, """
    host = "0.0.0.0"
    port = 5555
    unknown = "keep"
    """)
    project_root = joinpath(root, "OptionsProject")
    mkpath(project_root)
    write(joinpath(project_root, "Project.toml"), "name = \"OptionsProject\"\n")
    Sourcebooks.record_recent!(project_root; config_path=config, limit=2)
    shared = Sourcebooks.load_options(config)
    @test shared.host == "0.0.0.0"
    @test shared.port == 5555
    @test length(Sourcebooks.read_recent(config)) == 1
    @test TOML.parsefile(config)["unknown"] == "keep"

    for index in 1:3
        dir = joinpath(root, "LimitProject$index")
        mkpath(dir)
        write(joinpath(dir, "Project.toml"), "name = \"LimitProject$index\"\n")
        Sourcebooks.record_recent!(dir; config_path=config, limit=2)
    end
    @test length(Sourcebooks.read_recent(config)) == 2

    # One struct drives the server.
    write(config, "host = \"127.0.0.1\"\nport = 0\nlaunch_browser = false\n")
    server_options = Sourcebooks.load_options(config)
    state = Sourcebooks.start_server(;
        options=server_options,
        token=SERVER_TOKEN,
        config_path=config,
        frontend_dir=SERVER_FRONTEND_ROOT,
    )
    try
        @test state.port > 0
        @test state.options.host == "127.0.0.1"
        @test state.options.port == 0
        @test !state.options.launch_browser
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: token comparison" tags=[:server, :slow] setup=[ServerSetup] begin
    @test Sourcebooks.secure_equals("abc", "abc")
    @test !Sourcebooks.secure_equals("abc", "abd")
    # Equal character count with different byte counts must not match.
    @test !Sourcebooks.secure_equals(String(UInt8[0x61, 0xc3]), "aé")
end

@testitem "server: msgpack codec" tags=[:server, :slow] setup=[ServerSetup] begin
    id = uuid4()
    moment = DateTime(2026, 5, 6, 7, 8, 9)
    encoded = Sourcebooks.pack_msgpack(Dict(
        "id" => id,
        "version" => v"0.1.0",
        "count" => 3,
        "flag" => true,
        "bytes" => UInt8[0x01, 0x02, 0x03],
        "floats" => Float64[1.5, 2.5],
        "when" => moment,
    ))
    decoded = Sourcebooks.unpack_msgpack(encoded)
    @test decoded["id"] == string(id)
    @test decoded["version"] == "0.1.0"
    @test decoded["count"] === Int64(3)
    @test decoded["flag"] === true
    @test decoded["bytes"] == UInt8[0x01, 0x02, 0x03]
    @test decoded["bytes"] isa Vector{UInt8}
    @test decoded["floats"] == Float64[1.5, 2.5]
    @test decoded["floats"] isa Vector{Float64}
    @test decoded["when"] == moment
end

@testitem "server: auto port fallback" tags=[:server, :slow] setup=[ServerSetup] begin
    config = joinpath(mktempdir(), "config.toml")
    first_state = Sourcebooks.start_server(;
        options=Sourcebooks.SourcebooksOptions(host="127.0.0.1", port=0),
        token=SERVER_TOKEN,
        config_path=config,
        frontend_dir=SERVER_FRONTEND_ROOT,
    )
    second_state = nothing
    try
        second_state = Sourcebooks.start_server(;
            options=Sourcebooks.SourcebooksOptions(host="127.0.0.1", port_hint=first_state.port),
            token=SERVER_TOKEN,
            config_path=config,
            frontend_dir=SERVER_FRONTEND_ROOT,
        )
        @test second_state.port > first_state.port
    finally
        second_state === nothing || Sourcebooks.stop_server!(second_state)
        Sourcebooks.stop_server!(first_state)
    end
end

@testitem "server: local server" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    try
        @testset "token auth" begin
            response = HTTP.get(base * "/ping"; status_exception=false)
            @test response.status == 200
            @test response_text(response) == "OK!"

            response = HTTP.get(base * "/"; cookies=false, status_exception=false)
            @test response.status == 403
            @test occursin("session token", response_text(response))

            response = HTTP.get(base * "/api/home";
                headers=auth_headers("wrong-token"),
                cookies=false,
                status_exception=false,
            )
            @test response.status == 403

            response = server_get("$base/?token=$SERVER_TOKEN"; headers=Pair{String,String}[])
            @test response.status == 200
            @test occursin("text/html", HTTP.header(response, "Content-Type"))
            @test occursin("Sourcebooks", response_text(response))
            @test !occursin(SERVER_TOKEN, response_text(response))
            @test occursin("sourcebooks_token=$SERVER_TOKEN", HTTP.header(response, "Set-Cookie"))
            @test HTTP.header(response, "Referrer-Policy") == "same-origin"
            @test HTTP.header(response, "X-Content-Type-Options") == "nosniff"

            response = server_get("$base/api/home?token=$SERVER_TOKEN"; headers=Pair{String,String}[])
            @test response.status == 200
            @test HTTP.header(response, "Content-Type") == "application/msgpack"
            @test occursin("sourcebooks_token=$SERVER_TOKEN", HTTP.header(response, "Set-Cookie"))

            response = server_get(base * "/api/home"; headers=cookie_headers())
            @test response.status == 200
            @test response_msgpack(response)["version"] == string(Sourcebooks.SOURCEBOOKS_VERSION)
        end

        @testset "api validation" begin
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => mktempdir()))
            @test response.status == 400
            @test occursin("Project.toml", response_msgpack(response)["error"])

            response = server_post(base * "/api/open", SERVER_TOKEN, Dict{String,Any}())
            @test response.status == 400
            @test haskey(response_msgpack(response), "error")

            # Truncated MessagePack bytes return 400 instead of 500.
            response = HTTP.request("POST", base * "/api/open";
                headers=vcat(auth_headers(), ["Content-Type" => "application/msgpack"]),
                body=UInt8[0xc1],
                status_exception=false,
            )
            @test response.status == 400
            @test haskey(response_msgpack(response), "error")

            # Non-string map keys return 400 instead of 500.
            response = HTTP.request("POST", base * "/api/open";
                headers=vcat(auth_headers(), ["Content-Type" => "application/msgpack"]),
                body=MsgPack.pack(Dict(1 => "bad")),
                status_exception=false,
            )
            @test response.status == 400

            response = server_post(base * "/api/sessions/not-a-uuid/close", SERVER_TOKEN)
            @test response.status == 400

            response = server_post(base * "/api/sessions/%C3%A9/close", SERVER_TOKEN)
            @test response.status == 400

            parent = mktempdir()
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "SheetField",
                "root" => parent,
                "sheets" => ["main.jl"],
            ))
            @test response.status == 400
            @test isempty(readdir(parent))

            response = HTTP.request("DELETE", base * "/api/home";
                headers=auth_headers(),
                status_exception=false,
            )
            @test response.status == 405

            response = server_get(base * "/api/missing")
            @test response.status == 404

            response = server_get(base * "/assets/missing.js")
            @test response.status == 404
            response = server_get(base * "/assets/..%2FProject.toml")
            @test response.status == 404
        end

        @testset "open and close a project" begin
            root = copy_server_example()
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
            @test response.status == 200
            session = response_msgpack(response)["session"]
            @test session["name"] == "ReactiveProject"
            @test session["status"] == "ready"
            @test session["runner_status"] == "paused"
            @test session["sheets"] == 5
            id = String(session["id"])
            session_id = UUID(id)
            running = state.sessions[session_id]

            # A repeated open reuses the paused session, even with a trailing slash.
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root * "/"))
            @test String(response_msgpack(response)["session"]["id"]) == id
            home = response_msgpack(server_get(base * "/api/home"))
            @test any(item -> String(item["id"]) == id, home["sessions"])

            # Starting the project is manual. A repeated open keeps a live session running.
            Sourcebooks.start_session!(state, session_id, running)
            @test Sourcebooks.wait_for_session_ready(running) === :ready
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
            @test response.status == 200
            reopened = response_msgpack(response)["session"]
            @test String(reopened["id"]) == id
            @test reopened["runner_status"] == "ready"
            @test state.sessions[session_id] === running
            @test running.runner_status === :ready

            write(joinpath(root, "pixel.png"), UInt8[0x89, 0x50, 0x4e, 0x47])
            response = server_get("$base/api/sessions/$id/file?path=pixel.png";
                headers=cookie_headers())
            @test response.status == 200
            @test HTTP.header(response, "Content-Type") == "image/png"
            @test response.body == UInt8[0x89, 0x50, 0x4e, 0x47]
            response = server_get("$base/api/sessions/$id/file?path=../pixel.png";
                headers=cookie_headers())
            @test response.status == 400

            response = server_post(base * "/api/sessions/$id/close", SERVER_TOKEN)
            @test response.status == 200
            @test isempty(response_msgpack(response)["home"]["sessions"])
            @test isempty(response_msgpack(server_get(base * "/api/home"))["sessions"])

            response = server_post(base * "/api/sessions/$id/close", SERVER_TOKEN)
            @test response.status == 404

            parent = mktempdir()
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "FreshLive",
                "root" => parent,
            ))
            @test response.status == 201
            created = response_msgpack(response)["session"]
            @test created["runner_status"] in ("starting", "hydrating", "ready")
            created_id = UUID(String(created["id"]))
            created_running = state.sessions[created_id]
            @test Sourcebooks.wait_for_session_ready(created_running) === :ready
            @test created_running.worker !== nothing
            @test !created_running.payload["stale"]
            response = server_post(base * "/api/sessions/$(created["id"])/close",
                SERVER_TOKEN)
            @test response.status == 200
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end
@testitem "server: editor routes and websocket actions" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        open_resp = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
        @test open_resp.status == 200
        session_id = String(response_msgpack(open_resp)["session"]["id"])

        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            hello = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            @test hello["type"] == "hello"

            initial = ws_receive_until(ws, msg -> msg["type"] == "session")
            @test initial["session"]["id"] == session_id
            @test initial["session"]["runner_status"] == "paused"
            ws_start_and_wait_ready(ws, session_id)

            diagnostics = ws_send_action(ws, "diagnostics", Dict("code" => "α = (1 + 2"))
            @test diagnostics["type"] == "diagnostics"
            @test length(diagnostics["diagnostics"]) == 1
            @test diagnostics["diagnostics"][1]["from"] == 10
            @test diagnostics["diagnostics"][1]["to"] == 10
            @test diagnostics["diagnostics"][1]["severity"] == "error"
            @test occursin(")", diagnostics["diagnostics"][1]["message"])
            @test isempty(ws_send_action(ws, "diagnostics", Dict("code" => "x = 1"))["diagnostics"])
            @test isempty(ws_send_action(ws, "diagnostics", Dict("code" => ""))["diagnostics"])

            preview = ws_send_action(ws, "render_markdown", Dict("text" => "# Preview\n\n**bold**"))
            @test preview["type"] == "markdown_preview"
            @test occursin("<h1>Preview</h1>", preview["body"])
            @test occursin("<strong>bold</strong>", preview["body"])

            # Update a cell and confirm reactive recomputation and auto-save on disk.
            ack = ws_send_action(ws, "update_cell", Dict(
                "cell_id" => "10000000-0000-4000-8000-000000000003",
                "code" => "weight = 2",
                "force_run" => true,
            ))
            @test ack["type"] == "ack"
            @test ack["session"]["cells"]["20000000-0000-4000-8000-000000000004"]["output"]["body"] == "22"
            @test ack["session"]["stats"]["cells_evaluated"] == 6
            reloaded = open_project(root)
            @test value(reloaded, :total) == 22

            added = ws_send_action(ws, "add_cell", Dict(
                "sheet" => "calculations.jl",
                "code" => "doubled=total*2",
                "index" => 1,
            ))
            @test added["type"] == "ack"
            new_id = String(added["cell_id"])
            @test added["session"]["cells"][new_id]["layer"] == "calculation"
            @test added["session"]["cells"][new_id]["output"]["body"] == "44"
            calc_sheet = only(filter(s -> s["name"] == "calculations.jl", added["session"]["sheets"]))
            @test first(calc_sheet["display_order"]) == new_id

            formatted = ws_send_action(ws, "format_cell", Dict("cell_id" => new_id))
            @test formatted["type"] == "ack"
            @test formatted["code"] == "doubled = total * 2"
            @test formatted["changed"]
            @test formatted["session"]["cells"][new_id]["code"] == "doubled = total * 2"
            @test formatted["session"]["stats"]["cells_evaluated"] == 0
            @test occursin("doubled = total * 2", read(joinpath(root, "src", "calculations.jl"), String))

            refused = ws_send_action(ws, "format_cell", Dict(
                "cell_id" => new_id,
                "code" => "doubled = (total * 2",
            ))
            @test refused["type"] == "error"
            @test refused["code"] == "format_error"
            @test occursin("syntax error", refused["message"])
            @test refused["diagnostics"][1]["severity"] == "error"
            @test formatted["session"]["cells"][new_id]["code"] == "doubled = total * 2"

            deleted = ws_send_action(ws, "delete_cell", Dict("cell_id" => new_id))
            @test deleted["type"] == "ack"
            @test !haskey(deleted["session"]["cells"], new_id)

            add_calc = ws_send_action(ws, "add_sheet", Dict("name" => "notes", "kind" => "calculation"))
            @test add_calc["type"] == "ack"
            @test add_calc["sheet"] == "notes.jl"
            @test isfile(joinpath(root, "src", "notes.jl"))
            calc_starter = add_calc["session"]["cells"][add_calc["cell_id"]]
            @test calc_starter["code"] == ""
            @test calc_starter["layer"] == "calculation"

            add_sum = ws_send_action(ws, "add_sheet", Dict("name" => "report", "kind" => "summary"))
            @test add_sum["type"] == "ack"
            @test Sourcebooks.read_sheet_file(joinpath(root, "src", "report.jl")).kind === :summary
            sum_starter = add_sum["session"]["cells"][add_sum["cell_id"]]
            @test sum_starter["code"] == ""
            @test sum_starter["layer"] == "summary"

            added_folder = ws_send_action(ws, "add_folder", Dict("name" => "empty_folder"))
            @test added_folder["type"] == "ack"
            @test added_folder["folder"] == "empty_folder"
            @test isdir(joinpath(root, "src", "empty_folder"))
            @test "empty_folder" in added_folder["session"]["folders"]
            @test added_folder["session"]["stats"]["cells_evaluated"] == 0
            deleted_folder = ws_send_action(ws, "delete_folder", Dict("name" => "empty_folder"))
            @test deleted_folder["type"] == "ack"
            @test !ispath(joinpath(root, "src", "empty_folder"))
            @test !("empty_folder" in deleted_folder["session"]["folders"])

            add_folder_sheet = ws_send_action(ws, "add_sheet", Dict(
                "name" => "docs/extra", "kind" => "summary"))
            @test add_folder_sheet["type"] == "ack"
            @test isfile(joinpath(root, "src", "docs", "extra.jl"))
            refused_folder = ws_send_action(ws, "delete_folder", Dict("name" => "docs"))
            @test refused_folder["type"] == "error"
            @test refused_folder["code"] == "invalid_argument"
            @test isfile(joinpath(root, "src", "docs", "extra.jl"))
            deleted_nonempty = ws_send_action(ws, "delete_folder", Dict(
                "name" => "docs", "recursive" => true))
            @test deleted_nonempty["type"] == "ack"
            @test !ispath(joinpath(root, "src", "docs"))
            @test !any(sheet -> startswith(sheet["name"], "docs/"),
                deleted_nonempty["session"]["sheets"])

            sum_cell = ws_send_action(ws, "add_cell", Dict("sheet" => "report.jl", "code" => "report_total = total"))
            @test sum_cell["type"] == "ack"
            @test sum_cell["session"]["cells"][String(sum_cell["cell_id"])]["layer"] == "summary"

            moved_sheet = ws_send_action(ws, "rename_sheet", Dict(
                "name" => "report.jl",
                "new_name" => "extra/summary",
            ))
            @test moved_sheet["type"] == "ack"
            @test moved_sheet["sheet"] == "extra/summary.jl"
            @test isfile(joinpath(root, "src", "extra", "summary.jl"))
            @test !ispath(joinpath(root, "src", "report.jl"))
            @test any(sheet -> sheet["name"] == "extra/summary.jl",
                moved_sheet["session"]["sheets"])

            # SheetCycleError rejects the edit and preserves the saved project.
            cycle_src = ws_send_action(ws, "add_cell", Dict(
                "sheet" => "notes.jl",
                "code" => "from_notes = total + 1",
            ))
            @test cycle_src["type"] == "ack"
            cycle_err = ws_send_action(ws, "add_cell", Dict(
                "sheet" => "inputs.jl",
                "code" => "loop_back = from_notes + 1",
            ))
            @test cycle_err["type"] == "error"
            @test cycle_err["code"] == "sheet_cycle"
            @test !occursin("loop_back", read(joinpath(root, "src", "inputs.jl"), String))

            del_notes = ws_send_action(ws, "delete_sheet", Dict("name" => "notes.jl"))
            @test del_notes["type"] == "ack"
            @test !ispath(joinpath(root, "src", "notes.jl"))
            del_report = ws_send_action(ws, "delete_sheet", Dict("name" => "extra/summary.jl"))
            @test del_report["type"] == "ack"

            bad_imp = ws_send_action(ws, "set_imports", Dict("imports" => ["x = 1"]))
            @test bad_imp["type"] == "error"
            @test bad_imp["code"] == "invalid_argument"

            good_imp = ws_send_action(ws, "set_imports", Dict("imports" => ["using TOML", "using UUIDs"]))
            @test good_imp["type"] == "ack"
            @test good_imp["session"]["imports"] == ["using TOML", "using UUIDs"]
            @test good_imp["session"]["import_error"] === nothing
            @test occursin("using UUIDs", read(joinpath(root, "src", "ReactiveProject.jl"), String))

            broken_imp = ws_send_action(ws, "set_imports", Dict("imports" => ["using NonExistentPkgSourcebooksTest"]))
            @test broken_imp["type"] == "ack"
            @test broken_imp["session"]["status"] == "invalid"
            @test broken_imp["session"]["import_error"] isa String

            fixed_imp = ws_send_action(ws, "set_imports", Dict("imports" => ["using TOML"]))
            @test fixed_imp["type"] == "ack"
            @test fixed_imp["session"]["status"] == "ready"
            @test fixed_imp["session"]["import_error"] === nothing

            readme = ws_send_action(ws, "read_text_file", Dict("path" => "README.md"))
            @test readme["type"] == "text_file"
            @test !readme["protected"]
            @test readme["protected_reason"] === nothing
            @test readme["writable"]
            edited_readme = readme["text"] * "\nRaw edit.\n"
            saved_readme = ws_send_action(ws, "write_text_file", Dict(
                "path" => "README.md",
                "text" => edited_readme,
                "revision" => readme["revision"],
            ))
            @test saved_readme["type"] == "text_file"
            @test saved_readme["text"] == edited_readme
            @test read(joinpath(root, "README.md"), String) == edited_readme
            stale = ws_send_action(ws, "write_text_file", Dict(
                "path" => "README.md",
                "text" => "stale",
                "revision" => readme["revision"],
            ))
            @test stale["type"] == "error"
            @test stale["code"] == "text_conflict"
            @test read(joinpath(root, "README.md"), String) == edited_readme
            overwritten = ws_send_action(ws, "write_text_file", Dict(
                "path" => "README.md",
                "text" => "overwritten",
                "overwrite" => true,
            ))
            @test overwritten["text"] == "overwritten"
            @test read(joinpath(root, "README.md"), String) == "overwritten"

            sheet_path = joinpath(root, "src", "inputs.jl")
            sheet_text = read(sheet_path, String)
            sheet_read = ws_send_action(ws, "read_text_file", Dict("path" => "src/inputs.jl"))
            @test sheet_read["protected"]
            @test occursin("Workbook sheet files", sheet_read["protected_reason"])
            refused = ws_send_action(ws, "write_text_file", Dict(
                "path" => "src/inputs.jl",
                "text" => sheet_text,
                "revision" => sheet_read["revision"],
            ))
            @test refused["type"] == "error"
            @test refused["code"] == "invalid_argument"
            @test occursin("protected", refused["message"])
            edited_sheet = replace(sheet_text, "weight = 2" => "weight = 3")
            @test edited_sheet != sheet_text
            saved_sheet = ws_send_action(ws, "write_text_file", Dict(
                "path" => "src/inputs.jl",
                "text" => edited_sheet,
                "revision" => sheet_read["revision"],
                "confirmed" => true,
            ))
            @test saved_sheet["type"] == "text_file"
            @test read(sheet_path, String) == edited_sheet
            running = state.sessions[UUID(session_id)]
            @test running.session.cells[UUID("10000000-0000-4000-8000-000000000003")].code == "weight = 3"

            disabled_sheet = ws_send_action(ws, "set_sheet_disabled", Dict(
                "name" => "inputs.jl", "disabled" => true))
            @test disabled_sheet["type"] == "ack"
            inputs_payload = only(filter(sheet -> sheet["name"] == "inputs.jl",
                disabled_sheet["session"]["sheets"]))
            @test inputs_payload["disabled"]
            @test inputs_payload["status"] == "disabled"
            locked_read = ws_send_action(ws, "read_text_file", Dict("path" => "src/inputs.jl"))
            locked_write = ws_send_action(ws, "write_text_file", Dict(
                "path" => "src/inputs.jl",
                "text" => locked_read["text"] * "\n# locked\n",
                "revision" => locked_read["revision"],
                "confirmed" => true,
            ))
            @test locked_write["type"] == "error"
            @test locked_write["code"] == "invalid_argument"
            @test occursin("disabled", locked_write["message"])

            project_read = ws_send_action(ws, "read_text_file", Dict("path" => "Project.toml"))
            @test project_read["protected"]
            @test occursin("Project.toml", project_read["protected_reason"])
            bad_project = ws_send_action(ws, "write_text_file", Dict(
                "path" => "Project.toml",
                "text" => "this is not toml [",
                "revision" => project_read["revision"],
                "confirmed" => true,
            ))
            @test bad_project["type"] == "error"
            @test bad_project["code"] == "invalid_argument"
        end

        paused_root = copy_server_example()
        paused_id, paused = Sourcebooks.open_session!(state, paused_root)
        @test paused.runner_status === :paused
        HTTP.WebSockets.open("ws://127.0.0.1:$(state.port)/ws?session_id=$paused_id";
            headers=ws_headers) do ws
            HTTP.WebSockets.receive(ws)
            ws_receive_until(ws, msg -> msg["type"] == "session")
            sheet_read = ws_send_action(ws, "read_text_file", Dict("path" => "src/inputs.jl"))
            edited_sheet = replace(sheet_read["text"], "weight = 1" => "weight = 4")
            saved_sheet = ws_send_action(ws, "write_text_file", Dict(
                "path" => "src/inputs.jl",
                "text" => edited_sheet,
                "revision" => sheet_read["revision"],
                "confirmed" => true,
            ))
            @test saved_sheet["type"] == "text_file"
            weight_id = UUID("10000000-0000-4000-8000-000000000003")
            @test paused.session.cells[weight_id].code == "weight = 4"
            @test paused.payload["cells"][string(weight_id)]["code"] == "weight = 4"

            project_read = ws_send_action(ws, "read_text_file", Dict("path" => "Project.toml"))
            edited_project = replace(project_read["text"],
                "version = \"0.1.0\"" => "version = \"0.1.1\"")
            saved_project = ws_send_action(ws, "write_text_file", Dict(
                "path" => "Project.toml",
                "text" => edited_project,
                "revision" => project_read["revision"],
                "confirmed" => true,
            ))
            @test saved_project["type"] == "text_file"
            @test saved_project["text"] == edited_project
            @test !haskey(saved_project, "environment")
            @test read(joinpath(paused_root, "Project.toml"), String) == edited_project
        end
        @test Sourcebooks.close_session!(state, paused_id)
    finally
        Sourcebooks.stop_server!(state)
    end
end
@testitem "server: project path safety" tags=[:server, :fast] setup=[ServerSetup] begin
    @testset "project path containment" begin
        root = mktempdir()
        write(joinpath(root, "Project.toml"), "name = \"TreeBook\"\n")
        mkpath(joinpath(root, "src"))
        write(joinpath(root, "src", "sheet1.jl"), "x = 1\n")

        @test_throws ArgumentError Sourcebooks.safe_project_path(root, "../outside")
        @test_throws ArgumentError Sourcebooks.safe_project_path(root, "/etc/passwd")
        @test_throws ArgumentError Sourcebooks.safe_project_path(root, "src/../README.md")

        if !Sys.iswindows()
            mktempdir() do other
                write(joinpath(other, "secret.txt"), "secret")
                symlink(joinpath(other, "secret.txt"), joinpath(root, "file-link"))
                symlink(other, joinpath(root, "dir-link"))
                @test_throws ArgumentError Sourcebooks.safe_project_path(root, "file-link")
                @test_throws ArgumentError Sourcebooks.safe_project_path(root, "dir-link/secret.txt")
            end
        end

        @test isfile(Sourcebooks.safe_project_path(root, "src/sheet1.jl"))
    end
end

@testitem "server: text file write validation" tags=[:server, :fast] setup=[ServerSetup] begin
    root = mktempdir()
    path = joinpath(root, "notes.txt")
    write(path, "first")
    payload = Sourcebooks.read_text_file_payload(root, "notes.txt")
    @test payload["text"] == "first"
    saved = Sourcebooks.write_text_file_payload(root, "notes.txt", "second";
        revision=payload["revision"])
    @test saved["text"] == "second"
    @test read(path, String) == "second"
    @test saved["revision"] != payload["revision"]

    @test_throws Sourcebooks.TextFileConflictError Sourcebooks.write_text_file_payload(
        root, "notes.txt", "stale"; revision=payload["revision"])
    @test read(path, String) == "second"

    overwritten = Sourcebooks.write_text_file_payload(root, "notes.txt", "third";
        revision=payload["revision"], overwrite=true)
    @test overwritten["text"] == "third"
    @test read(path, String) == "third"

    @test_throws ArgumentError Sourcebooks.write_text_file_payload(root, "notes.txt",
        repeat("x", Sourcebooks.MAX_TEXT_BYTES + 1); overwrite=true)
    @test_throws ArgumentError Sourcebooks.write_text_file_payload(root, "../outside",
        "x"; overwrite=true)
    @test_throws ArgumentError Sourcebooks.write_text_file_payload(root, "missing.txt",
        "x"; overwrite=true)
    @test read(path, String) == "third"

    @test Sourcebooks.protected_text_file_kind(nothing, "Project.toml") === :project_toml
    @test Sourcebooks.protected_text_file_kind(nothing, "Manifest.toml") === :manifest
    @test Sourcebooks.protected_text_file_kind(nothing, "README.md") === :plain
    @test Sourcebooks.text_file_writable(root, "notes.txt")
    @test !Sourcebooks.text_file_writable(root, "missing.txt")
end

@testitem "server: markdown preview renders rich content safely" tags=[:server, :fast] setup=[ServerSetup] begin
    dollar = string(Char(36))
    text = """
    # Heading

    - first
    - second

    | A | B |
    | --- | --- |
    | 1 | 2 |

    > quoted

    ```julia
    x = 1
    ```

    Inline `code`, [Guide](docs/guide.md), and $(dollar)x^2$(dollar) math.
    """
    html = Sourcebooks.markdown_preview_html(text)
    @test occursin("<h1 data-line=\"1\">Heading</h1>", html)
    @test occursin("<ul data-line=\"3\">", html)
    @test occursin("<li data-line=\"4\">", html)
    @test occursin("<table data-line=\"6\" data-line-end=\"8\">", html)
    @test occursin("<tr data-line=\"8\">", html)
    @test occursin("<blockquote data-line=\"10\">", html)
    @test occursin("<pre data-line=\"12\" data-line-end=\"14\">", html)
    @test occursin("<p data-line=\"16\">", html)
    @test occursin("language-julia", html)
    @test occursin("<code>code</code>", html)
    @test occursin("<a href=\"docs/guide.md\">Guide</a>", html)
    @test occursin("<span class=\"tex\">$(dollar)x^2$(dollar)</span>", html)

    nested = Sourcebooks.markdown_preview_html("""
    - first
      - nested
    - second

    ```julia
    x = 1
    y = 2
    ```

    Setext
    ===
    """)
    @test occursin("<ul data-line=\"1\">", nested)
    @test occursin("<li data-line=\"1\">", nested)
    @test occursin("<ul data-line=\"2\">", nested)
    @test occursin("<li data-line=\"2\">", nested)
    @test occursin("<pre data-line=\"5\" data-line-end=\"8\">", nested)
    @test occursin("<h1 data-line=\"10\" data-line-end=\"11\">Setext</h1>", nested)
    @test_throws ArgumentError Sourcebooks.markdown_preview_html(repeat("x", Sourcebooks.MAX_MARKDOWN_PREVIEW_BYTES))

    root = mktempdir()
    write(joinpath(root, "pixel.png"), UInt8[0x89, 0x50, 0x4e, 0x47])
    image = Sourcebooks.project_image_file(root, "pixel.png")
    @test image["content_type"] == "image/png"
    @test String(image["bytes"]) == "\x89PNG"
    @test_throws ArgumentError Sourcebooks.project_image_file(root, "notes.md")
    @test_throws ArgumentError Sourcebooks.project_image_file(root, "../pixel.png")
end
@testitem "server: shutdown closes active websockets" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    ws_url = "ws://127.0.0.1:$(state.port)/ws?token=$SERVER_TOKEN"
    ready = Channel{Bool}(1)
    client_task = @async begin
        try
            HTTP.WebSockets.open(ws_url) do ws
                HTTP.WebSockets.receive(ws)
                put!(ready, true)
                for _ in ws
                end
            end
        catch
        end
    end
    @test take!(ready)
    Sourcebooks.stop_server!(state)
    wait(client_task)
    @test isempty(state.clients)
    @test isempty(state.sessions)
end

@testitem "server: project workers" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = open_active_session!(state, root)
        @test Sourcebooks.worker_alive(running.worker)
        worker = running.worker
        @test Sourcebooks.close_session!(state, id)
        @test !Malt.isrunning(worker)

        root2 = copy_server_example()
        _, running2 = open_active_session!(state, root2)
        worker2 = running2.worker
        @test Sourcebooks.worker_alive(worker2)
        Sourcebooks.stop_server!(state)
        @test !Malt.isrunning(worker2)
    finally
        Sourcebooks.stop_server!(state)
    end
end
@testitem "server: import package names parse every form" tags=[:server, :slow] setup=[ServerSetup] begin
    parse = Sourcebooks.import_package_names
    @test parse(["using TOML"]) == ["TOML"]
    @test parse(["using TOML, Dates"]) == ["TOML", "Dates"]
    @test parse(["using TOML: parse, print"]) == ["TOML"]
    @test parse(["import TOML.parse"]) == ["TOML"]
    @test parse(["import TOML as T"]) == ["TOML"]
    @test parse(["import TOML.parse as p"]) == ["TOML"]
    @test parse(["using TOML.parse: parse"]) == ["TOML"]
    @test parse(["import TOML, Dates"]) == ["TOML", "Dates"]
    @test parse(["using TOML", "using TOML"]) == ["TOML"]
    @test parse(["using .Relative", "using ..Parent"]) == String[]
    @test parse(["# using Comment", "", "x = 1"]) == String[]
    @test parse(["  using   TOML  "]) == ["TOML"]
    @test parse(["using TOML\nusing Dates"]) == ["TOML", "Dates"]
    @test parse("using TOML # config files") == ["TOML"]
    @test parse("using TOML; import Dates as D") == ["TOML", "Dates"]
    @test parse("using TOML,\n    Dates") == ["TOML", "Dates"]
    @test parse("using ΔWorkbook") == ["ΔWorkbook"]
    @test parse("\"\"\"\nusing NotAnImport\n\"\"\"") == String[]
end

@testitem "server: unreferenced dependencies are removed" tags=[:server, :slow] setup=[ServerSetup] begin
    root = mktempdir()
    mkpath(joinpath(root, "src"))
    mkpath(joinpath(root, "test"))
    mkpath(joinpath(root, ".git"))
    write(joinpath(root, "Project.toml"), """
    name = "ScanProject"
    uuid = "11111111-1111-4111-8111-111111111111"

    [deps]
    TOML = "fa267f1f-6049-4f14-aa54-33bafae1ed76"
    UnusedDep = "22222222-2222-4222-8222-222222222222"
    TestOnlyDep = "33333333-3333-4333-8333-333333333333"
    CellDep = "44444444-4444-4444-8444-444444444444"
    HiddenDep = "77777777-7777-4777-8777-777777777777"
    DisabledDep = "88888888-8888-4888-8888-888888888888"

    [weakdeps]
    WeakDep = "55555555-5555-4555-8555-555555555555"

    [extras]
    ExtraDep = "66666666-6666-4666-8666-666666666666"
    Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"
    """)
    # The entry file keeps the old module imports until the next save, so the
    # scan must ignore it. A cell import still counts.
    write(joinpath(root, "src", "ScanProject.jl"),
        "module ScanProject\nusing TOML\nusing UnusedDep\ninclude(\"sheet1.jl\")\nend\n")
    cells = [Sourcebooks.Cell("begin; using CellDep; x = 1; end"),
        Sourcebooks.Cell("using DisabledDep"; disabled=true)]
    sheet = Sourcebooks.SheetFile("sheet1.jl"; cells)
    Sourcebooks.write_sheet_file(joinpath(root, "src", "sheet1.jl"), sheet)
    write(joinpath(root, "test", "runtests.jl"), "using TestOnlyDep # test helpers\n")
    write(joinpath(root, ".git", "ignored.jl"), "using HiddenDep\n")

    removed = Sourcebooks.unreferenced_dependencies(root, ["using TOML"])
    # HiddenDep is named only in `.git`, so the scan skips it and removal drops it.
    @test removed == ["HiddenDep", "UnusedDep"]
end

@testitem "server: compat picker writes and guards custom ranges" tags=[:server, :slow] setup=[ServerSetup] begin
    text = """
    name = "CompatProject"
    uuid = "11111111-1111-4111-8111-111111111111"

    [deps]
    TOML = "fa267f1f-6049-4f14-aa54-33bafae1ed76"

    [compat]
    TOML = "~1.0"
    julia = "1.13"
    """

    versioned = Sourcebooks.compat_choice_text(text, "TOML", "version"; value="1.6.1")
    @test Sourcebooks.project_compat_text(versioned, "TOML") == "=1.6.1"
    @test occursin("julia = \"1.13\"", versioned)
    @test !Sourcebooks.compat_is_custom("=1.6.1")
    @test Sourcebooks.compat_is_custom("~1.0")

    latest = Sourcebooks.compat_choice_text(versioned, "TOML", "latest")
    @test Sourcebooks.project_compat_text(latest, "TOML") === nothing
    @test occursin("julia = \"1.13\"", latest)

    custom = Sourcebooks.compat_choice_text(text, "TOML", "custom"; value=">= 1.6, < 2")
    @test Sourcebooks.project_compat_text(custom, "TOML") == ">= 1.6, < 2"
    @test Sourcebooks.compat_is_custom(">= 1.6, < 2")

    @test_throws ArgumentError Sourcebooks.compat_choice_text(text, "TOML", "latest")
    cleared = Sourcebooks.compat_choice_text(text, "TOML", "clear")
    @test Sourcebooks.project_compat_text(cleared, "TOML") === nothing
    @test Sourcebooks.project_compat_text(text, "TOML") == "~1.0"

    @test_throws ArgumentError Sourcebooks.compat_choice_text(text, "TOML", "custom"; value="bad")
    @test_throws ArgumentError Sourcebooks.compat_choice_text(text, "TOML", "version"; value="not-a-version")
    @test_throws ArgumentError Sourcebooks.project_text_with_compat(text, "TOML", "bad range")

    added = Sourcebooks.project_text_with_compat(
        "name = \"NoCompat\"\n\n[deps]\nTOML = \"fa267f1f-6049-4f14-aa54-33bafae1ed76\"\n",
        "TOML", "=1.0.3",
    )
    @test Sourcebooks.project_compat_text(added, "TOML") == "=1.0.3"
    @test occursin("[compat]", added)
    @test Sourcebooks.project_text_with_compat(added, "TOML", nothing) ==
        "name = \"NoCompat\"\n\n[deps]\nTOML = \"fa267f1f-6049-4f14-aa54-33bafae1ed76\"\n"
end

@testitem "server: failed environment jobs restore project and manifest bytes" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = open_active_session!(state, root)
        project_path = joinpath(root, "Project.toml")
        manifest_path = joinpath(root, "Manifest-v$(VERSION.major).$(VERSION.minor).toml")
        cp(joinpath(root, "Manifest.toml"), manifest_path)
        original_project = read(project_path, String)
        original_manifest = read(manifest_path, String)
        corrupt = "write($(repr(project_path)), \"broken\"); " *
            "write($(repr(manifest_path)), \"\"); exit(1)"
        fail_cmd = `$(Base.julia_cmd()) --startup-file=no -e $corrupt`

        # A version change writes Project.toml and restores both files on failure.
        Sourcebooks.apply_package_compat(state, id, running, "TOML", "version";
            value="1.0.3", command=fail_cmd)
        @test timedwait(() -> Sourcebooks.package_state_payload(running)["status"] != "running", 30) == :ok
        @test Sourcebooks.package_state_payload(running)["status"] == "error"
        @test read(project_path, String) == original_project
        @test read(manifest_path, String) == original_manifest

        # A full Project.toml write restores both files too.
        write(project_path, original_project)
        write(manifest_path, original_manifest)
        edited = replace(original_project, "julia = \"1.13\"" => "julia = \"1.13\"\nTOML = \"=1.0.3\"")
        Sourcebooks.apply_project_toml(state, id, running, edited; command=fail_cmd)
        @test timedwait(() -> Sourcebooks.package_state_payload(running)["status"] != "running", 30) == :ok
        @test Sourcebooks.package_state_payload(running)["status"] == "error"
        @test read(project_path, String) == original_project
        @test read(manifest_path, String) == original_manifest

        # A raw Project.toml save uses the same environment snapshot and restore.
        write(project_path, original_project)
        write(manifest_path, original_manifest)
        current = Sourcebooks.read_text_file_payload(root, "Project.toml")
        job, label, saved = Sourcebooks.apply_environment_text_file(
            state, id, running, "Project.toml", edited;
            revision=current["revision"], label="update Project.toml",
            command=fail_cmd,
        )
        @test job > 0
        @test label == "update Project.toml"
        @test saved["text"] == edited
        @test timedwait(() -> Sourcebooks.package_state_payload(running)["status"] != "running", 30) == :ok
        @test Sourcebooks.package_state_payload(running)["status"] == "error"
        @test read(project_path, String) == original_project
        @test read(manifest_path, String) == original_manifest

        # Explicit package operations also snapshot and restore the environment.
        write(project_path, original_project)
        write(manifest_path, original_manifest)
        Sourcebooks.start_package_job!(state, id, running; label="resolve",
            cmd=fail_cmd, restart=true)
        @test timedwait(() -> Sourcebooks.package_state_payload(running)["status"] != "running", 30) == :ok
        @test read(project_path, String) == original_project
        @test read(manifest_path, String) == original_manifest
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: typed runner protocol worker" tags=[:server, :slow] setup=[ServerSetup] begin
    using SourcebooksRunner

    state, _ = start_test_server()
    worker = Sourcebooks.start_project_worker()
    try
        root = copy_server_example()
        pong = Sourcebooks.runner_call(worker, SourcebooksRunner.Ping())
        @test pong isa SourcebooksRunner.Pong
        @test pong.pid == Malt.remote_eval_fetch(worker, :(getpid()))

        opened = Sourcebooks.runner_call(worker,
            SourcebooksRunner.OpenWorkspace(root, "RunnerProtocolTest", ["using TOML"]))
        @test opened isa SourcebooksRunner.WorkspaceOpened

        weight_id = uuid4()
        path = joinpath(root, "src", "sheet.jl")
        ran = Sourcebooks.runner_call(worker, SourcebooksRunner.RunCells([
            SourcebooksRunner.CellSpec(weight_id, "weight = 1", path),
        ]))
        @test ran isa SourcebooksRunner.RunResponse
        @test length(ran.results) == 1
        @test ran.results[1].status === :ok
        @test ran.results[1].output["body"] == "1"

        completion = Sourcebooks.runner_call(worker,
            SourcebooksRunner.CompleteRequest("wei", 3))
        @test completion isa SourcebooksRunner.CompleteResponse
        @test any(item -> item["label"] == "weight", completion.payload["items"])

        docs = Sourcebooks.runner_call(worker, SourcebooksRunner.DocsRequest(""))
        @test docs isa SourcebooksRunner.DocsResponse
        @test docs.payload["query"] == ""

        table_id = uuid4()
        table = Sourcebooks.runner_call(worker, SourcebooksRunner.RunCells([
            SourcebooksRunner.CellSpec(table_id,
                "page_table = (value = collect(1:25),)", path),
        ]))
        @test table.results[1].status === :ok
        page = Sourcebooks.runner_call(worker,
            SourcebooksRunner.OutputPageRequest(table_id, 1))
        @test page isa SourcebooksRunner.OutputPageResponse
        @test length(page.output["body"]["rows"]) == 10
        @test page.output["body"]["has_more"]
        report_table = Sourcebooks.runner_call(worker,
            SourcebooksRunner.FormatCellRequest(table_id,
                SourcebooksRunner.REPORT_TABLE_ROWS; mode=:report))
        @test report_table isa SourcebooksRunner.FormatCellResponse
        @test length(report_table.output["body"]["rows"]) == 25
        @test !report_table.output["body"]["has_more"]
        invalid_page = Sourcebooks.runner_call(worker,
            SourcebooksRunner.OutputPageRequest(table_id, -1))
        @test invalid_page isa SourcebooksRunner.ErrorResponse
        @test invalid_page.error.code == "invalid_argument"

        failed = Sourcebooks.runner_call(worker, SourcebooksRunner.RunCells([
            SourcebooksRunner.CellSpec(uuid4(), "broken = (1 +", path),
            SourcebooksRunner.CellSpec(uuid4(), "not_run = 1", path),
        ]))
        @test failed isa SourcebooksRunner.RunResponse
        @test length(failed.results) == 1
        @test failed.results[1].status === :error
        @test failed.results[1].error.code == "evaluation_error"

        cleared = Sourcebooks.runner_call(worker,
            SourcebooksRunner.ClearWorkspace(; symbols=[:weight], cells=[weight_id]))
        @test cleared isa SourcebooksRunner.WorkspaceCleared
        after_clear = Sourcebooks.runner_call(worker, SourcebooksRunner.RunCells([
            SourcebooksRunner.CellSpec(uuid4(), "weight + 1", path),
        ]))
        @test after_clear.results[1].status === :error

        reopened = Sourcebooks.runner_call(worker,
            SourcebooksRunner.OpenWorkspace(root, "RunnerProtocolTest", ["using TOML"]))
        @test reopened isa SourcebooksRunner.WorkspaceOpened
        closed = Sourcebooks.runner_call(worker, SourcebooksRunner.CloseWorkspace())
        @test closed isa SourcebooksRunner.WorkspaceClosed
        missing = Sourcebooks.runner_call(worker,
            SourcebooksRunner.DocsRequest("weight"))
        @test missing isa SourcebooksRunner.ErrorResponse
        @test missing.error.code == "not_found"

        dead_worker = Sourcebooks.start_project_worker()
        Sourcebooks.stop_project_worker(dead_worker)
        @test_throws Sourcebooks.WorkerLostError Sourcebooks.runner_call(
            dead_worker, SourcebooksRunner.Ping(),
        )
    finally
        Sourcebooks.stop_project_worker(worker)
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: worker loss keeps the model and hydrates a new worker" tags=[:server, :slow] setup=[ServerSetup] begin
    using SourcebooksRunner

    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = open_active_session!(state, root)
        weight_id = "10000000-0000-4000-8000-000000000003"
        total_id = "20000000-0000-4000-8000-000000000004"
        @test running.runner_status === :ready
        @test running.payload["runner_status"] == "ready"
        @test !running.payload["stale"]

        worker = running.worker
        Sourcebooks.stop_project_worker(worker)
        @test_throws Sourcebooks.WorkerLostError Sourcebooks.runner_request!(
            running, SourcebooksRunner.CompleteRequest("wei", 3),
        )
        @test running.runner_status === :lost
        @test running.worker === nothing
        @test running.payload["runner_status"] == "lost"
        @test running.payload["stale"]
        @test all(cell -> cell["stale"], values(running.payload["cells"]))
        @test running.session !== nothing
        @test length(running.session.cells) == 15
        @test running.session.statuses[UUID(weight_id)] === :ok

        frame = Sourcebooks.restart_worker!(running, id)
        @test frame.kind == "structural"
        @test running.runner_status === :ready
        @test Sourcebooks.worker_alive(running.worker)
        @test running.payload["runner_status"] == "ready"
        @test !running.payload["stale"]
        @test all(cell -> !get(cell, "stale", false), values(running.payload["cells"]))
        @test running.payload["cells"][total_id]["output"]["body"] == "17"

        frame, _ = Sourcebooks.worker_mutate!(state, id, running, "update_cell", Dict(
            "cell_id" => weight_id,
            "code" => "weight = 2",
            "force_run" => true,
        ))
        @test frame.kind == "value"
        @test frame.session["cells"][total_id]["output"]["body"] == "22"
        @test running.session.statuses[UUID(total_id)] === :ok
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: open returns a server frame before hydration completes" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = Sourcebooks.open_session!(state, root)
        @test running.session !== nothing
        @test running.worker === nothing
        @test running.payload["runner_status"] == "paused"
        @test running.payload["stale"]
        @test all(cell -> cell["stale"], values(running.payload["cells"]))
        @test !isempty(running.payload["cells"])

        starting_frame = Sourcebooks.start_session!(state, id, running)
        @test starting_frame.session["runner_status"] == "starting"
        @test Sourcebooks.wait_for_session_ready(running) === :ready
        @test running.payload["runner_status"] == "ready"
        @test !running.payload["stale"]
        @test all(cell -> !get(cell, "stale", false), values(running.payload["cells"]))
        @test running.payload["cells"]["20000000-0000-4000-8000-000000000004"]["output"]["body"] == "17"
        @test Sourcebooks.worker_alive(running.worker)

        statuses = Symbol[]
        progress = Set{UUID}[]
        frame = Sourcebooks.restart_worker!(running, id;
            on_status=status -> push!(statuses, status),
            on_progress=ids -> push!(progress, Set{UUID}(ids)),
        )
        @test :hydrating in statuses
        @test length(progress) >= 2
        @test union(progress...) == Set(keys(running.session.cells))
        @test frame.session["runner_status"] == "ready"
        @test !frame.session["stale"]

        root2 = copy_server_example()
        id2, running2 = Sourcebooks.open_session!(state, root2)
        Sourcebooks.start_session!(state, id2, running2)
        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$id2"
        headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
        HTTP.WebSockets.open(ws_url; headers=headers) do ws
            ws_receive_until(ws, message -> message["type"] == "hello")
            session_message = ws_receive_until(ws, message -> message["type"] == "session")
            if get(session_message["session"], "runner_status", nothing) != "ready"
                session_message = ws_receive_until(ws,
                    message -> message["type"] == "session" &&
                        get(message["session"], "runner_status", nothing) == "ready";
                    limit=100)
            end
            @test session_message["session"]["runner_status"] == "ready"
            @test session_message["session"]["cells"]["20000000-0000-4000-8000-000000000004"]["output"]["body"] == "17"
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: print report renders live remote outputs" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    root = copy_server_example()
    try
        id, running = open_active_session!(state, root)
        report = Sourcebooks.worker_read(running, "print_report",
            Dict("sheets" => ["reports/summary.jl"]))["report"]
        cells = only(report["sheets"])["cells"]
        @test length(cells) == 3
        @test all(cell -> cell["output"] !== nothing, cells)
        @test all(cell -> cell["error"] === nothing, cells)
        @test any(cell -> cell["output"]["mime"] == Sourcebooks.TABLE_MIME, cells)
        @test any(cell -> cell["output"]["mime"] == "text/html", cells)
        @test Sourcebooks.close_session!(state, id)
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: saved server edits load in plain Julia" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = open_active_session!(state, root)
        Sourcebooks.worker_mutate!(state, id, running, "update_cell", Dict(
            "cell_id" => "10000000-0000-4000-8000-000000000003",
            "code" => "weight = 2",
            "force_run" => true,
        ))
        entry = joinpath(root, "src", "ReactiveProject.jl")
        plain = Base.include(Module(:PlainServerParity), entry)
        @test Base.invokelatest(getproperty, plain, :weight) == 2
        @test Base.invokelatest(getproperty, plain, :total) == 22
        @test Base.invokelatest(getproperty, plain, :headline) ==
              "Total across branches: 22"
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: stored render snapshots round trip, invalidate, and stay capped" tags=[:server, :fast] setup=[ServerSetup] begin
    root = joinpath(mktempdir(), "SnapshotProject")
    session = Sourcebooks.new_project(root; name="SnapshotProject")
    x_id = UUID("81000000-0000-4000-8000-000000000001")
    y_id = UUID("81000000-0000-4000-8000-000000000002")
    Sourcebooks.add_cell!(session, "sheet1.jl", "x = 1"; id=x_id)
    Sourcebooks.add_cell!(session, "sheet1.jl", "y = x + 1"; id=y_id)
    Sourcebooks.save_project(session)

    payload = Sourcebooks.session_state_payload(uuid4(), session;
        cache=Sourcebooks.PayloadCache())
    cells = Sourcebooks.snapshot_cells_from_payload(payload)
    @test length(cells) == 2
    @test cells[x_id].source_hash == Sourcebooks.source_hash("x = 1")
    @test cells[x_id].mime == "text/plain"
    @test cells[x_id].body == "1"

    config = joinpath(mktempdir(), "config.toml")
    @test Sourcebooks.write_snapshot(config, root, cells) == 2
    path = Sourcebooks.snapshot_path(config, root)
    @test isfile(path)
    @test filesize(path) <= Sourcebooks.MAX_SNAPSHOT_BYTES
    loaded = Sourcebooks.read_snapshot(config, root)
    @test loaded !== nothing
    @test length(loaded) == 2
    @test loaded[y_id].body == "2"

    remote = Sourcebooks.prepare_remote_session(root)
    stale = Set(keys(remote.cells))
    remote_payload = Sourcebooks.session_state_payload(uuid4(), remote;
        cache=Sourcebooks.PayloadCache())
    @test Sourcebooks.apply_snapshot!(remote_payload, loaded, stale) == 2
    @test remote_payload["cells"][string(x_id)]["output"]["body"] == "1"
    @test remote_payload["cells"][string(x_id)]["stale"] === true

    changed = Sourcebooks.session_state_payload(uuid4(), remote;
        cache=Sourcebooks.PayloadCache())
    changed["cells"][string(x_id)]["code"] = "x = 2"
    @test Sourcebooks.apply_snapshot!(changed, loaded, stale) == 1
    @test changed["cells"][string(x_id)]["output"] === nothing
    @test changed["cells"][string(y_id)]["output"]["body"] == "2"

    # A rewritten snapshot replaces the old entry for a cell.
    replacement = Dict(x_id => Sourcebooks.SnapshotCell(
        Sourcebooks.source_hash("x = 1"), "text/plain", "9"))
    @test Sourcebooks.write_snapshot(config, root, replacement) == 1
    rewritten = Sourcebooks.read_snapshot(config, root)
    @test length(rewritten) == 1
    @test rewritten[x_id].body == "9"

    # Missing, corrupt, and oversized files fall back without an exception.
    @test Sourcebooks.read_snapshot(config, joinpath(mktempdir(), "MissingProject")) === nothing
    write(path, "{broken")
    @test Sourcebooks.read_snapshot(config, root) === nothing
    write(path, repeat("x", Sourcebooks.MAX_SNAPSHOT_BYTES + 1))
    @test Sourcebooks.read_snapshot(config, root) === nothing

    # A snapshot copied under another project's state directory is ignored.
    @test Sourcebooks.write_snapshot(config, root, cells) == 2
    other_root = joinpath(mktempdir(), "OtherProject")
    mkpath(other_root)
    other_path = Sourcebooks.snapshot_path(config, other_root)
    mkpath(dirname(other_path))
    cp(path, other_path; force=true)
    @test Sourcebooks.read_snapshot(config, other_root) === nothing

    # The writer drops whole cells until the encoded file fits the byte cap.
    cap_root = joinpath(mktempdir(), "CapProject")
    mkpath(cap_root)
    big = Dict{UUID,Sourcebooks.SnapshotCell}()
    for index in 1:200
        big[uuid4()] = Sourcebooks.SnapshotCell(
            Sourcebooks.source_hash("x = $index"), "text/plain",
            repeat("x", 5_000))
    end
    stored = Sourcebooks.write_snapshot(config, cap_root, big)
    @test 0 < stored < 200
    cap_path = Sourcebooks.snapshot_path(config, cap_root)
    @test filesize(cap_path) <= Sourcebooks.MAX_SNAPSHOT_BYTES
    capped = Sourcebooks.read_snapshot(config, cap_root)
    @test capped !== nothing
    @test length(capped) == stored
end

@testitem "server: open serves a stored snapshot without starting a worker" tags=[:server, :fast] setup=[ServerSetup] begin
    root = joinpath(mktempdir(), "PausedProject")
    session = Sourcebooks.new_project(root; name="PausedProject")
    x_id = UUID("82000000-0000-4000-8000-000000000001")
    Sourcebooks.add_cell!(session, "sheet1.jl", "x = 1"; id=x_id)
    Sourcebooks.save_project(session)
    payload = Sourcebooks.session_state_payload(uuid4(), session;
        cache=Sourcebooks.PayloadCache())
    cells = Sourcebooks.snapshot_cells_from_payload(payload)

    state, _ = start_test_server()
    try
        Sourcebooks.write_snapshot(state.config_path, root, cells)
        id, running = Sourcebooks.open_session!(state, root)
        @test running.runner_status === :paused
        @test running.worker === nothing
        @test running.starting === nothing
        @test running.payload["runner_status"] == "paused"
        @test running.payload["stale"]
        @test all(cell -> cell["stale"], values(running.payload["cells"]))
        @test running.payload["cells"][string(x_id)]["output"]["body"] == "1"
        @test_throws Sourcebooks.ProjectPausedError Sourcebooks.wait_for_session_active(running)
        @test Sourcebooks.close_session!(state, id)
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: stored snapshot streams live results and paused start" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    total_id = "20000000-0000-4000-8000-000000000004"
    try
        root = copy_server_example()
        id, running = open_active_session!(state, root)
        @test running.payload["cells"][total_id]["output"]["body"] == "17"
        snapshot_file = Sourcebooks.snapshot_path(state.config_path, root)
        @test isfile(snapshot_file)
        @test Sourcebooks.read_snapshot(state.config_path, root) !== nothing
        @test Sourcebooks.close_session!(state, id)

        # A reopen serves the stored frame paused before hydration starts.
        reopened_id, reopened = Sourcebooks.open_session!(state, root)
        @test reopened.runner_status === :paused
        @test reopened.worker === nothing
        @test reopened.payload["runner_status"] == "paused"
        @test reopened.payload["stale"]
        @test all(cell -> cell["stale"], values(reopened.payload["cells"]))
        @test reopened.payload["cells"][total_id]["output"]["body"] == "17"
        Sourcebooks.start_session!(state, reopened_id, reopened)
        @test Sourcebooks.wait_for_session_ready(reopened) === :ready
        @test !reopened.payload["stale"]
        @test reopened.payload["cells"][total_id]["output"]["body"] == "17"

        # A successful edit rewrites the snapshot with the new output.
        weight_id = "10000000-0000-4000-8000-000000000003"
        edited, _ = Sourcebooks.worker_mutate!(state, reopened_id, reopened,
            "update_cell", Dict("cell_id" => weight_id, "code" => "weight = 2",
                "force_run" => true))
        @test edited.session["cells"][total_id]["output"]["body"] == "22"
        after_edit = Sourcebooks.read_snapshot(state.config_path, root)
        @test after_edit !== nothing
        @test after_edit[UUID(total_id)].body == "22"
        Sourcebooks.worker_mutate!(state, reopened_id, reopened,
            "update_cell", Dict("cell_id" => weight_id, "code" => "weight = 1",
                "force_run" => true))
        @test Sourcebooks.read_snapshot(state.config_path, root)[UUID(total_id)].body == "17"
        @test Sourcebooks.close_session!(state, reopened_id)

        # Opening a project boots nothing until the user runs the code.
        paused_id, paused = Sourcebooks.open_session!(state, root)
        @test paused.runner_status === :paused
        @test paused.worker === nothing
        @test paused.payload["cells"][total_id]["output"]["body"] == "17"
        error = try
            Sourcebooks.worker_mutate!(state, paused_id, paused, "update_cell",
                Dict("cell_id" => "10000000-0000-4000-8000-000000000003",
                    "code" => "weight = 2", "force_run" => true))
            nothing
        catch err
            err
        end
        @test error isa Sourcebooks.ProjectPausedError

        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$paused_id"
        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            hello = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            @test hello["type"] == "hello"
            initial = ws_receive_until(ws, message -> message["type"] == "session")
            @test initial["session"]["runner_status"] == "paused"
            @test initial["session"]["cells"][total_id]["output"]["body"] == "17"

            request_id = string(uuid4())
            HTTP.WebSockets.send(ws, Sourcebooks.pack_msgpack(Dict(
                "type" => "start_project",
                "request_id" => request_id,
                "session_id" => string(paused_id),
            )))
            ack_seen = false
            saw_partial = false
            saw_partial_snapshot = false
            saw_ready = false
            merged_cells = Dict{String,Any}(
                String(key) => Dict{String,Any}(value)
                for (key, value) in initial["session"]["cells"]
            )
            for _ in 1:200
                message = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                if get(message, "request_id", nothing) == request_id
                    @test message["type"] == "ack"
                    ack_seen = true
                end
                if !(message["type"] in ("session", "ack")) || !haskey(message, "session")
                    continue
                end
                frame_session = message["session"]
                if message["kind"] == "structural"
                    merged_cells = Dict{String,Any}(
                        String(key) => Dict{String,Any}(value)
                        for (key, value) in frame_session["cells"]
                    )
                else
                    for (cell_id, delta) in frame_session["cells"]
                        current = get(merged_cells, cell_id, Dict{String,Any}())
                        merged_cells[cell_id] = merge(current, Dict{String,Any}(delta))
                    end
                end
                status = get(frame_session, "runner_status", nothing)
                if status === "hydrating" || status === "starting"
                    stale_ids = [cell_id for (cell_id, cell) in merged_cells
                        if get(cell, "stale", false)]
                    live_ids = [cell_id for (cell_id, cell) in merged_cells
                        if !get(cell, "stale", false)]
                    if !isempty(stale_ids) && !isempty(live_ids)
                        saw_partial = true
                        if any(cell_id -> get(
                                get(merged_cells[cell_id], "output", nothing),
                                "body", nothing) !== nothing, stale_ids)
                            saw_partial_snapshot = true
                        end
                    end
                end
                if status === "ready"
                    @test !frame_session["stale"]
                    saw_ready = true
                    break
                end
            end
            @test ack_seen
            @test saw_ready
            @test saw_partial
            @test saw_partial_snapshot
        end
        @test Sourcebooks.wait_for_session_ready(paused) === :ready
        @test paused.runner_status === :ready
        @test !paused.payload["stale"]
        @test paused.payload["cells"][total_id]["output"]["body"] == "17"
        @test Sourcebooks.close_session!(state, paused_id)

        # The HTTP open route opens projects paused.
        response = server_post(base * "/api/open", SERVER_TOKEN,
            Dict{String,Any}("path" => root))
        @test response.status == 200
        session_summary = response_msgpack(response)["session"]
        @test session_summary["runner_status"] == "paused"
        paused_running = state.sessions[UUID(String(session_summary["id"]))]
        @test paused_running.worker === nothing
        @test Sourcebooks.close_session!(state, UUID(String(session_summary["id"])))

        # A corrupt snapshot file does not block open.
        broken_root = copy_server_example()
        broken_file = Sourcebooks.snapshot_path(state.config_path, broken_root)
        mkpath(dirname(broken_file))
        write(broken_file, "{broken")
        broken_id, broken = Sourcebooks.open_session!(state, broken_root)
        @test broken.runner_status === :paused
        @test broken.payload["cells"][total_id]["output"] === nothing
        @test Sourcebooks.close_session!(state, broken_id)
    finally
        Sourcebooks.stop_server!(state)
    end
end
