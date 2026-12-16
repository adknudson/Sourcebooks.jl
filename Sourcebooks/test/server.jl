# Test items for the server area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=server julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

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

    const SERVER_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")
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

    struct ServerCatalogPreview end
    Base.show(io::IO, ::ServerCatalogPreview) = print(io, "first\nsecond\t", repeat("α", 1_000))

    struct ServerSVGPreview end
    Base.show(io::IO, ::MIME"image/svg+xml", ::ServerSVGPreview) = print(io, "<svg/>")
    Base.show(io::IO, ::MIME"image/png", ::ServerSVGPreview) = write(io, zeros(UInt8, 3))

    function ws_receive_until(ws, predicate; limit::Int=20)
        for _ in 1:limit
            message = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            predicate(message) && return message
        end
        error("Did not receive matching WebSocket message within $limit frames.")
    end

    function server_apply!(state, session_id, kind, data=Dict{String,Any}())
        running = Sourcebooks.get_running_session(state, UUID(session_id))
        return Sourcebooks.worker_mutate!(state, UUID(session_id), running, kind,
            Dict{String,Any}(data))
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

@testitem "server: frontend asset path" tags=[:server, :slow] setup=[ServerSetup] begin
    frontend = Sourcebooks.default_frontend_dir()
    @test isdir(frontend)
    @test frontend == normpath(joinpath(pkgdir(Sourcebooks), "frontend"))
    @test isfile(joinpath(frontend, "editor.html"))
    @test isfile(joinpath(frontend, "theme.js"))
    @test isfile(joinpath(frontend, "theme-map.js"))
    @test isfile(joinpath(frontend, "theme-picker.css"))
    @test isfile(joinpath(frontend, "components", "ThemePicker.js"))
end

@testitem "server: visual value edits save through the session" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = Sourcebooks.open_session!(state, root)
        snap_url = "http://127.0.0.1:$(state.port)/api/sessions/$id"
        initial = response_msgpack(server_get(snap_url))
        entries = Dict(entry["name"] => entry for entry in initial["catalog"])
        @test entries["weight"]["visual_editor"] === nothing
        @test entries["weight"]["editable"] === false
        @test entries["right"]["visual_editor"]["kind"] == "vector"
        @test entries["right"]["editable"] === true
        @test entries["left"]["visual_editor"]["kind"] == "vector"
        @test entries["left"]["editable"] === false
        @test entries["total"]["editable"] === false
        @test entries["total"]["edit_reason"] isa String

        data = Sourcebooks.worker_read(running, "visual_edit_data", Dict("name" => "right"))
        @test data["editor_kind"] == "vector"
        @test data["items"] == [5, 7]

        frame, _ = server_apply!(state, id, "update_visual_value",
            Dict("name" => "right", "value" => [5, 8]))
        right_id = "10000000-0000-4000-8000-000000000002"
        total_id = "20000000-0000-4000-8000-000000000004"
        @test frame.session["cells"][right_id]["code"] == "right = [5, 8]"
        @test frame.session["cells"][right_id]["status"] == "ok"
        @test frame.session["cells"][total_id]["output"]["body"] == "18"
        saved = read(joinpath(root, "src", "inputs.jl"), String)
        @test occursin("right = [5, 8]", saved)
        fresh = Sourcebooks.call_worker_snapshot(running.worker)
        @test only(filter(e -> e["name"] == "right", fresh["catalog"]))["editable"] === true

        @test_throws Sourcebooks.WorkerActionError server_apply!(state, id, "update_visual_value",
            Dict("name" => "right", "value" => [5, "bad"]))
        @test occursin("right = [5, 8]", read(joinpath(root, "src", "inputs.jl"), String))
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: asset content types" tags=[:server, :slow] setup=[ServerSetup] begin
    @test Sourcebooks.asset_content_type("app.js") == "text/javascript; charset=utf-8"
    @test Sourcebooks.asset_content_type("app.css") == "text/css; charset=utf-8"
    @test Sourcebooks.asset_content_type("index.html") == "text/html; charset=utf-8"
    @test Sourcebooks.asset_content_type("theme.json") == "application/json; charset=utf-8"
    @test Sourcebooks.asset_content_type("NOTICE.md") == "text/markdown; charset=utf-8"
    @test Sourcebooks.asset_content_type("icon.png") == "image/png"
    @test Sourcebooks.asset_content_type("icon.svg") == "image/svg+xml; charset=utf-8"
    @test Sourcebooks.asset_content_type("font.woff") == "font/woff"
    @test Sourcebooks.asset_content_type("font.woff2") == "font/woff2"
    @test Sourcebooks.asset_content_type("app.wasm") == "application/wasm"
    @test Sourcebooks.asset_content_type("app.map") == "application/json; charset=utf-8"
    @test Sourcebooks.asset_content_type("app.bin") === nothing
    @test Sourcebooks.asset_content_type("no-extension") === nothing
end

@testitem "server: asset extension allowlist" tags=[:server, :slow] setup=[ServerSetup] begin
    root = mktempdir()
    write(joinpath(root, "index.html"), "ok")
    write(joinpath(root, "asset.bin"), "binary")
    state = Sourcebooks.start_server(;
        options=Sourcebooks.SourcebooksOptions(host="127.0.0.1", port=0),
        token=SERVER_TOKEN,
        config_path=joinpath(mktempdir(), "config.toml"),
        frontend_dir=root,
    )
    try
        base = "http://127.0.0.1:$(state.port)"
        response = server_get(base * "/assets/index.html")
        @test response.status == 200
        @test HTTP.header(response, "Content-Type") == "text/html; charset=utf-8"

        response = server_get(base * "/assets/asset.bin")
        @test response.status == 404
        @test occursin("Asset type not supported", response_text(response))
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: trailing semicolon output suppression" tags=[:server, :slow] setup=[ServerSetup] begin
    @test Sourcebooks.suppresses_output("x = 1;")
    @test Sourcebooks.suppresses_output("x = 1; # keep the binding")
    @test Sourcebooks.suppresses_output("function f()\n    return 1\nend;")
    @test !Sourcebooks.suppresses_output("x = 1")
    @test !Sourcebooks.suppresses_output("")
end

@testitem "server: package inventory reads project files" tags=[:server, :slow] setup=[ServerSetup] begin
    root = copy_server_example()
    versions = Sourcebooks.project_dependency_versions(root)
    @test haskey(versions, "TOML")
    @test !isempty(versions["TOML"])

    inventory = Sourcebooks.package_inventory(root)
    @test any(entry -> entry["name"] == "TOML", inventory["installed"])
    @test !("TOML" in inventory["available"])
end

@testitem "server: package operation commands" tags=[:server, :slow] setup=[ServerSetup] begin
    root = mktempdir()
    instantiate = Sourcebooks.package_operation_command(root, "instantiate")
    args = collect(String.(instantiate.exec))
    @test "--color=yes" in args
    @test "--project=$(root)" in args
    @test "--startup-file=no" in args
    @test any(arg -> occursin("Pkg.instantiate()", arg), args)

    add = Sourcebooks.package_operation_command(root, "add", ["DataFrames", "TOML"])
    add_args = collect(String.(add.exec))
    @test any(arg -> occursin("[\"DataFrames\", \"TOML\"]", arg) &&
        occursin("Pkg.PackageSpec", arg), add_args)

    update_all = Sourcebooks.package_operation_command(root, "update")
    @test any(arg -> occursin("Pkg.update()", arg), collect(String.(update_all.exec)))

    resolve = Sourcebooks.package_operation_command(root, "resolve")
    @test any(arg -> occursin("Pkg.resolve()", arg), collect(String.(resolve.exec)))

    @test_throws ArgumentError Sourcebooks.package_operation_command(root, "add")
    @test_throws ArgumentError Sourcebooks.package_operation_command(root, "add", ["bad name"])
    @test_throws ArgumentError Sourcebooks.package_operation_command(root, "add", ["x; rm -rf /"])
    @test_throws ArgumentError Sourcebooks.package_operation_command(root, "explode")
end

@testitem "server: compact catalog previews" tags=[:server, :slow] setup=[ServerSetup] begin
    preview = Sourcebooks.catalog_preview(ServerCatalogPreview())
    @test startswith(preview, "first second ")
    @test !occursin('\n', preview)
    @test endswith(preview, "…")
    @test ncodeunits(preview) <= 123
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
    @test render([1, 2, 3])["mime"] == "text/plain"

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

@testitem "server: recent projects store" tags=[:server, :slow] setup=[ServerSetup] begin
    root = mktempdir()
    config = joinpath(root, "nested", "config.toml")
    first_root = joinpath(root, "First")
    second_root = joinpath(root, "Second")
    mkpath(first_root)
    mkpath(second_root)
    write(joinpath(first_root, "Project.toml"), "name = \"FirstBook\"\n")
    write(joinpath(second_root, "Project.toml"), "name = \"SecondBook\"\n")

    @test isempty(Sourcebooks.read_recent(config))

    first = Sourcebooks.record_recent!(first_root;
        config_path=config,
        now=DateTime(2026, 1, 2, 3, 4, 5),
    )
    @test first.name == "FirstBook"
    @test first.last_opened == "2026-01-02T03:04:05"

    recent = Sourcebooks.read_recent(config)
    @test length(recent) == 1
    @test recent[1].root == abspath(first_root)

    Sourcebooks.record_recent!(second_root; config_path=config)
    recent = Sourcebooks.read_recent(config)
    @test [entry.name for entry in recent] == ["SecondBook", "FirstBook"]

    Sourcebooks.record_recent!(first_root; config_path=config)
    recent = Sourcebooks.read_recent(config)
    @test [entry.name for entry in recent] == ["FirstBook", "SecondBook"]

    write(config, "[[[")
    @test isempty(Sourcebooks.read_recent(config))

    # Trailing slashes and non-string TOML fields stay valid.
    slash_dir = joinpath(root, "NoTomlDir")
    mkpath(slash_dir)
    @test Sourcebooks.project_name(slash_dir * "/") == "NoTomlDir"

    Sourcebooks.record_recent!(first_root; config_path=config)
    Sourcebooks.record_recent!(first_root * "/"; config_path=config)
    recent = Sourcebooks.read_recent(config)
    @test length(recent) == 1
    @test !endswith(recent[1].root, "/")

    Sourcebooks.record_recent!(second_root; config_path=config)
    remaining = Sourcebooks.forget_recent!(first_root; config_path=config)
    @test [entry.name for entry in remaining] == ["SecondBook"]
    @test [entry.name for entry in Sourcebooks.read_recent(config)] == ["SecondBook"]
    @test length(Sourcebooks.forget_recent!(joinpath(root, "Missing"); config_path=config)) == 1

    data = TOML.parsefile(config)
    data["host"] = "127.0.0.1"
    Sourcebooks.write_config_data(data, config)
    @test isempty(Sourcebooks.clear_recent!(config_path=config))
    cleared = TOML.parsefile(config)
    @test cleared["host"] == "127.0.0.1"
    @test isempty(cleared["recent"])
    @test isempty(Sourcebooks.clear_recent!(config_path=config))
    @test isempty(Sourcebooks.read_recent(config))

    write(config, "[[recent]]\nroot = \"$(escape_string(first_root))\"\nname = 123\nlast_opened = 456\n")
    recent = Sourcebooks.read_recent(config)
    @test length(recent) == 1
    @test recent[1].name == "First"
    @test recent[1].last_opened == ""

    directory_config = mkpath(joinpath(root, "directory-config.toml"))
    existing = joinpath(directory_config, "keep.txt")
    write(existing, "keep this file")
    @test_throws ArgumentError Sourcebooks.clear_recent!(config_path=directory_config)
    @test read(existing, String) == "keep this file"

    if !Sys.iswindows() && !Sys.isapple()
        withenv("SOURCEBOOKS_CONFIG" => "", "XDG_CONFIG_HOME" => "") do
            @test Sourcebooks.default_config_path() == joinpath(homedir(), ".config", "Sourcebooks", "config.toml")
        end
    end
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

@testitem "server: theme store" tags=[:server, :slow] setup=[ServerSetup] begin
    config_root = mktempdir()
    config = joinpath(config_root, "config.toml")
    themes = joinpath(config_root, "themes")
    write(config, "host = \"127.0.0.1\"\nrecent_limit = 3\n")

    start_theme_server() = Sourcebooks.start_server(;
        options=Sourcebooks.resolve_options(; host="127.0.0.1", port=0, config_path=config),
        token=SERVER_TOKEN,
        config_path=config,
        frontend_dir=SERVER_FRONTEND_ROOT,
    )

    @test isfile(joinpath(SERVER_FRONTEND_ROOT, "themes", "dark_vs.json"))
    @test isfile(joinpath(SERVER_FRONTEND_ROOT, "themes", "light_vs.json"))

    @test Sourcebooks.parse_theme_document("""
    {
      // a comment
      "a": "http://example.com/not-a-comment",
      "b": "/* not a comment */",
      "c": "a \\" // still a string",
      "d": [1, 2,],
    }
    """) == Dict(
        "a" => "http://example.com/not-a-comment",
        "b" => "/* not a comment */",
        "c" => "a \" // still a string",
        "d" => [1, 2],
    )
    @test Sourcebooks.parse_theme_document("{/* block */\"a\": 1,}") == Dict("a" => 1)

    state = start_theme_server()
    base = "http://127.0.0.1:$(state.port)"
    try
        payload = response_msgpack(server_get("$base/api/theme"))
        @test payload["mode"] == "system"
        @test payload["theme"] === nothing
        @test payload["light"]["type"] == "light"
        @test payload["dark"]["type"] == "dark"
        @test length(payload["light"]["colors"]) > 10
        @test length(payload["dark"]["tokenColors"]) > 10
        @test payload["error"] === nothing
        @test any(choice -> choice["id"] == "dark", payload["builtins"])

        set_dark = response_msgpack(server_post(base * "/api/theme", SERVER_TOKEN,
            Dict("theme" => "dark")))
        @test set_dark["mode"] == "dark"
        @test set_dark["theme"]["id"] == "dark"
        @test set_dark["theme"]["type"] == "dark"
        @test Sourcebooks.load_options(config).theme == "dark"
        config_data = TOML.parsefile(config)
        @test config_data["theme"] == "dark"
        @test config_data["host"] == "127.0.0.1"
        @test config_data["recent_limit"] == 3

        bad_theme = server_post(base * "/api/theme", SERVER_TOKEN,
            Dict("theme" => "missing.json"))
        @test bad_theme.status == 400
        @test Sourcebooks.load_options(config).theme == "dark"

        custom_text = """
        {
          // comments are allowed
          "name": "Custom Test",
          "type": "dark",
          "colors": {
            "editor.background": "#101010",
            "editor.foreground": "#EEEEEE",
          },
          "tokenColors": [
            { "scope": "comment", "settings": { "foreground": "#00FF00" } },
          ],
        }
        """
        imported = response_msgpack(server_post(base * "/api/theme/import", SERVER_TOKEN,
            Dict("name" => "custom.json", "content" => custom_text)))
        @test imported["mode"] == "custom.json"
        @test imported["theme"]["name"] == "Custom Test"
        @test imported["theme"]["type"] == "dark"
        @test imported["theme"]["colors"]["editor.background"] == "#101010"
        @test isfile(joinpath(themes, "custom.json"))
        @test "custom.json" in imported["imported"]
        @test Sourcebooks.load_options(config).theme == "custom.json"

        broken = server_post(base * "/api/theme/import", SERVER_TOKEN,
            Dict("name" => "broken.json", "content" => "{ broken"))
        @test broken.status == 400
        @test !isfile(joinpath(themes, "broken.json"))
        still_custom = response_msgpack(server_get("$base/api/theme"))
        @test still_custom["mode"] == "custom.json"

        write(joinpath(themes, "inherits-custom.json"), """{"include":"./custom.json"}""")
        for parent in ("custom.json", "inherits-custom.json")
            rejected = server_post(base * "/api/theme/import", SERVER_TOKEN, Dict(
                "name" => "custom.json", "content" => """{"include":"./$parent"}""",
            ))
            @test rejected.status == 400
            @test read(joinpath(themes, "custom.json"), String) == custom_text
            @test response_msgpack(server_get("$base/api/theme"))["theme"] == imported["theme"]
        end

        config_text = read(config, String)
        rm(config)
        mkdir(config)
        try
            rejected = server_post(base * "/api/theme/import", SERVER_TOKEN, Dict(
                "name" => "custom.json", "content" => """{"name":"Replacement","type":"light"}""",
            ))
            @test rejected.status == 400
            @test read(joinpath(themes, "custom.json"), String) == custom_text
            @test response_msgpack(server_get("$base/api/theme"))["theme"] == imported["theme"]
        finally
            rm(config)
            write(config, config_text)
        end

        write(joinpath(themes, "parent.json"), """
        {
          "name": "Parent",
          "colors": {
            "editor.background": "#202020",
            "titleBar.activeBackground": "#303030",
          },
          "tokenColors": [
            { "scope": "comment", "settings": { "foreground": "#00FF00" } },
          ],
        }
        """)
        child_text = """
        {
          "name": "Child",
          "include": "./parent.json",
          "colors": { "editor.background": "#111111" },
          "tokenColors": [
            { "scope": "keyword", "settings": { "foreground": "#FF00FF" } },
          ],
        }
        """
        merged = response_msgpack(server_post(base * "/api/theme/import", SERVER_TOKEN,
            Dict("name" => "child.json", "content" => child_text)))
        @test merged["theme"]["name"] == "Child"
        @test merged["theme"]["colors"]["editor.background"] == "#111111"
        @test merged["theme"]["colors"]["titleBar.activeBackground"] == "#303030"
        @test length(merged["theme"]["tokenColors"]) == 2
        @test merged["theme"]["type"] == "dark"
    finally
        Sourcebooks.stop_server!(state)
    end

    # A broken configured file falls back while keeping the built-ins.
    write(config, "theme = \"broken.json\"\n")
    write(joinpath(themes, "broken.json"), "{ broken")
    state = start_theme_server()
    base = "http://127.0.0.1:$(state.port)"
    try
        broken_payload = response_msgpack(server_get("$base/api/theme"))
        @test broken_payload["mode"] == "broken.json"
        @test broken_payload["theme"] === nothing
        @test broken_payload["light"]["type"] == "light"
        @test broken_payload["dark"]["type"] == "dark"
        @test broken_payload["error"] isa String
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
    state, config = start_test_server()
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

        @testset "static assets" begin
            response = server_get(base * "/assets/launcher.js")
            @test response.status == 200
            @test occursin("text/javascript", HTTP.header(response, "Content-Type"))
            @test occursin("requestMsgPack", response_text(response))

            response = server_get(base * "/assets/msgpack.js")
            @test response.status == 200
            @test occursin("text/javascript", HTTP.header(response, "Content-Type"))
            @test occursin("createCodec", response_text(response))

            response = server_get(base * "/assets/style.css")
            @test response.status == 200
            @test occursin("text/css", HTTP.header(response, "Content-Type"))

            for (asset, mime) in [
                ("editor.js", "text/javascript"),
                ("theme.js", "text/javascript"),
                ("theme-map.js", "text/javascript"),
                ("theme-picker.css", "text/css"),
                ("components/ThemePicker.js", "text/javascript"),
                ("themes/NOTICE.md", "text/markdown"),
                ("themes/dark_vs.json", "application/json"),
                ("editor.css", "text/css"),
                ("fonts/juliamono.css", "text/css"),
                ("imports/CodemirrorPlutoSetup.js", "text/javascript"),
                ("common/Connection.js", "text/javascript"),
                ("common/TimeFormat.js", "text/javascript"),
                ("components/CellInput.js", "text/javascript"),
                ("components/RunArea.js", "text/javascript"),
                ("components/Cell.js", "text/javascript"),
                ("components/SheetTabs.js", "text/javascript"),
                ("components/ImportsDrawer.js", "text/javascript"),
                ("components/ImportsPanel.js", "text/javascript"),
                ("components/ProjectTree.js", "text/javascript"),
                ("components/TextViewer.js", "text/javascript"),
                ("common/Layout.js", "text/javascript"),
                ("common/Editors.js", "text/javascript"),
            ]
                asset_resp = server_get(base * "/assets/" * asset)
                @test asset_resp.status == 200
                @test occursin(mime, HTTP.header(asset_resp, "Content-Type"))
            end

            theme_asset = response_text(server_get(base * "/assets/theme.js"))
            @test occursin("initTheme", theme_asset)
            @test occursin("isDarkTheme", theme_asset)
            mapping_asset = response_text(server_get(base * "/assets/theme-map.js"))
            @test occursin("themeVariables", mapping_asset)
            @test occursin("--cm-color-comment", mapping_asset)
            picker_asset = response_text(server_get(base * "/assets/components/ThemePicker.js"))
            @test occursin("Open theme file", picker_asset)
            @test occursin("setThemeSelection", picker_asset)

            response = server_get(base * "/assets/missing.js")
            @test response.status == 404

            response = server_get(base * "/assets/..%2FProject.toml")
            @test response.status == 404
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
        end

        @testset "path suggestions" begin
            parent = mktempdir()
            mkpath(joinpath(parent, "Alpha"))
            mkpath(joinpath(parent, "Alpine"))
            mkpath(joinpath(parent, "Beta"))

            response = server_get(base * "/api/paths?path=" * joinpath(parent, "Al"))
            @test response.status == 200
            matches = response_msgpack(response)["matches"]
            @test any(match -> endswith(match, "Alpha/"), matches)
            @test any(match -> endswith(match, "Alpine/"), matches)
            @test !any(match -> endswith(match, "Beta/"), matches)
        end

        @testset "open and close a project" begin
            root = copy_server_example()
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
            @test response.status == 200
            session = response_msgpack(response)["session"]
            @test session["name"] == "ReactiveProject"
            @test session["status"] == "ready"
            @test session["sheets"] == 3
            id = String(session["id"])

            recent = Sourcebooks.read_recent(config)
            @test recent[1].name == "ReactiveProject"
            @test recent[1].root == abspath(root)

            # A second open request reuses the live session, even with a trailing slash.
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root * "/"))
            @test String(response_msgpack(response)["session"]["id"]) == id
            @test length(Sourcebooks.read_recent(config)) == 1

            # Forget one entry, then clear the list. The live session stays.
            seed_root = mktempdir()
            write(joinpath(seed_root, "Project.toml"), "name = \"SeedBook\"\n")
            Sourcebooks.record_recent!(seed_root; config_path=config)
            @test [entry["name"] for entry in response_msgpack(server_get(base * "/api/home"))["recent"]] ==
                ["SeedBook", "ReactiveProject"]

            forgot = server_post(base * "/api/recent/forget", SERVER_TOKEN, Dict("root" => seed_root))
            @test forgot.status == 200
            forgot_home = response_msgpack(forgot)["home"]
            @test [entry["name"] for entry in forgot_home["recent"]] == ["ReactiveProject"]
            @test length(forgot_home["sessions"]) == 1
            @test [entry.name for entry in Sourcebooks.read_recent(config)] == ["ReactiveProject"]

            @test server_post(base * "/api/recent/forget", SERVER_TOKEN, Dict{String,Any}()).status == 400

            cleared = server_post(base * "/api/recent/clear", SERVER_TOKEN)
            @test cleared.status == 200
            cleared_home = response_msgpack(cleared)["home"]
            @test isempty(cleared_home["recent"])
            @test length(cleared_home["sessions"]) == 1
            @test isempty(Sourcebooks.read_recent(config))
            @test TOML.parsefile(config) isa AbstractDict
            @test isempty(response_msgpack(server_post(base * "/api/recent/clear", SERVER_TOKEN))["home"]["recent"])

            ws_url = "ws://127.0.0.1:$(state.port)/ws"
            HTTP.WebSockets.open(ws_url; headers=["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]) do ws
                hello = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test hello["type"] == "hello"
                response = server_post(base * "/api/recent/clear", SERVER_TOKEN)
                @test response.status == 200
                pushed = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test pushed["type"] == "home"
                @test isempty(pushed["home"]["recent"])
                @test length(pushed["home"]["sessions"]) == 1
            end

            response = server_post(base * "/api/sessions/$id/close", SERVER_TOKEN)
            @test response.status == 200
            @test isempty(response_msgpack(response)["home"]["sessions"])
            @test isempty(response_msgpack(server_get(base * "/api/home"))["sessions"])

            response = server_post(base * "/api/sessions/$id/close", SERVER_TOKEN)
            @test response.status == 404
        end

        @testset "create a project with the default sheet" begin
            parent = mktempdir()
            payload = Dict(
                "folder" => "NewBook",
                "module" => "NewBook",
                "root" => parent,
            )
            response = server_post(base * "/api/new", SERVER_TOKEN, payload)
            @test response.status == 201
            session = response_msgpack(response)["session"]
            @test session["name"] == "NewBook"
            @test session["sheets"] == 1

            root = joinpath(parent, "NewBook")
            source = joinpath(root, "src")
            @test isfile(joinpath(root, ".gitignore"))
            @test isfile(joinpath(source, "NewBook.jl"))
            sheet = Sourcebooks.read_sheet_file(joinpath(source, "sheet1.jl"))
            @test sheet.kind === :calculation
            @test isempty(sheet.cells)
            @test !isfile(joinpath(source, "summary.jl"))
            @test !isfile(joinpath(source, "inputs.jl"))
            @test !isfile(joinpath(source, "calculations.jl"))

            id = String(session["id"])
            snap = response_msgpack(server_get(base * "/api/sessions/$id"))
            @test isempty(snap["imports"])
            @test server_post(base * "/api/sessions/$id/close", SERVER_TOKEN).status == 200
        end

        @testset "create a project keeps the folder spelling and normalizes the module" begin
            parent = mktempdir()
            payload = Dict(
                "folder" => "My Awesome Project",
                "root" => parent,
            )
            response = server_post(base * "/api/new", SERVER_TOKEN, payload)
            @test response.status == 201
            session = response_msgpack(response)["session"]
            @test session["name"] == "MyAwesomeProject"

            root = joinpath(parent, "My Awesome Project")
            @test isdir(root)
            @test isfile(joinpath(root, "Project.toml"))
            @test isfile(joinpath(root, "src", "MyAwesomeProject.jl"))
            @test occursin("module MyAwesomeProject", read(
                joinpath(root, "src", "MyAwesomeProject.jl"), String))
            @test TOML.parsefile(joinpath(root, "Project.toml"))["name"] == "MyAwesomeProject"

            id = String(session["id"])
            @test server_post(base * "/api/sessions/$id/close", SERVER_TOKEN).status == 200
        end

        @testset "create a project rejects module names that conflict with the starter sheet" begin
            parent = mktempdir()
            payload = Dict("folder" => "sheet1", "root" => parent)
            for module_name in ("", "sheet1")
                response = server_post(base * "/api/new", SERVER_TOKEN,
                    merge(payload, Dict("module" => module_name)))
                @test response.status == 400
                @test occursin("Choose a different module name", response_msgpack(response)["error"])
                @test isempty(readdir(parent))
            end

            response = server_post(base * "/api/new", SERVER_TOKEN,
                merge(payload, Dict("module" => "Sheet1Project")))
            @test response.status == 201
            @test isfile(joinpath(parent, "sheet1", "src", "sheet1.jl"))
            id = String(response_msgpack(response)["session"]["id"])
            @test server_post(base * "/api/sessions/$id/close", SERVER_TOKEN).status == 200
        end

        @testset "create a project rejects bad folder names" begin
            parent = mktempdir()
            bad_folders = ["", "   ", "a/b", "..", ".", "a\\b"]
            for folder in bad_folders
                response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                    "folder" => folder,
                    "module" => "GoodName",
                    "root" => parent,
                ))
                @test response.status == 400
            end
            @test isempty(readdir(parent))

            # A module name that starts with a digit is not a valid Julia identifier.
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "2024 budget",
                "root" => parent,
            ))
            @test response.status == 400
            @test isempty(readdir(parent))

            # A bare Julia keyword is rejected when the module name comes from the folder.
            for keyword in ("end", "true", "module")
                response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                    "folder" => keyword,
                    "root" => parent,
                ))
                @test response.status == 400
            end
            @test isempty(readdir(parent))

            # An explicit module name must also be a valid Julia identifier.
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "Numbered",
                "module" => "2024Budget",
                "root" => parent,
            ))
            @test response.status == 400
            @test !ispath(joinpath(parent, "Numbered"))

            # A file with the folder name cannot become a project folder.
            clash = joinpath(parent, "Taken")
            write(clash, "not a folder")
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "Taken",
                "module" => "Taken",
                "root" => parent,
            ))
            @test response.status == 400
            @test read(clash, String) == "not a folder"

            # An existing non-empty folder stays untouched.
            occupied = mkpath(joinpath(parent, "Busy"))
            write(joinpath(occupied, "keep.txt"), "hello")
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "Busy",
                "module" => "Busy",
                "root" => parent,
            ))
            @test response.status == 400
            @test isfile(joinpath(occupied, "keep.txt"))
            @test !isfile(joinpath(occupied, "Project.toml"))

            # An existing empty folder is accepted.
            empty_folder = mkpath(joinpath(parent, "Fresh Place"))
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "Fresh Place",
                "module" => "FreshPlace",
                "root" => parent,
            ))
            @test response.status == 201
            @test isfile(joinpath(empty_folder, "Project.toml"))
            id = String(response_msgpack(response)["session"]["id"])
            @test server_post(base * "/api/sessions/$id/close", SERVER_TOKEN).status == 200

            # A missing parent directory is rejected.
            response = server_post(base * "/api/new", SERVER_TOKEN, Dict(
                "folder" => "Nope",
                "module" => "Nope",
                "root" => joinpath(parent, "missing"),
            ))
            @test response.status == 400
        end

        @testset "websocket messages" begin
            url = "ws://127.0.0.1:$(state.port)/ws"
            ws_headers = [
                "Cookie" => "sourcebooks_token=$SERVER_TOKEN",
                "Origin" => "https://proxy.example.test",
            ]
            HTTP.WebSockets.open(url; headers=ws_headers) do ws
                hello = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test hello["type"] == "hello"
                @test hello["version"] == string(Sourcebooks.SOURCEBOOKS_VERSION)

                HTTP.WebSockets.send(ws, Sourcebooks.pack_msgpack(Dict("type" => "ping")))
                pong = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test pong["type"] == "pong"

                HTTP.WebSockets.send(ws, Sourcebooks.pack_msgpack(Dict("type" => "refresh")))
                refreshed = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test refreshed["type"] == "home"
                @test haskey(refreshed["home"], "sessions")

                # Opening and closing a session broadcasts home updates to live sockets.
                root = copy_server_example()
                open_resp = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
                @test open_resp.status == 200
                opened_id = String(response_msgpack(open_resp)["session"]["id"])

                pushed_open = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test pushed_open["type"] == "home"
                @test any(item -> String(item["id"]) == opened_id, pushed_open["home"]["sessions"])

                close_resp = server_post(base * "/api/sessions/$opened_id/close", SERVER_TOKEN)
                @test close_resp.status == 200
                pushed_close = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test pushed_close["type"] == "home"
                @test isempty(pushed_close["home"]["sessions"])
            end

            bad_url = "ws://127.0.0.1:$(state.port)/ws?token=wrong"
            @test_throws Exception HTTP.WebSockets.open(bad_url) do ws
                HTTP.WebSockets.receive(ws)
            end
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

        @testset "editor html and session snapshot routes" begin
            unauth = HTTP.get("$base/edit?id=$session_id"; cookies=false, status_exception=false)
            @test unauth.status == 403

            page = server_get("$base/edit?id=$session_id&token=$SERVER_TOKEN"; headers=Pair{String,String}[])
            @test page.status == 200
            @test occursin("text/html", HTTP.header(page, "Content-Type"))
            page_body = response_text(page)
            @test occursin("/assets/editor.js", page_body)
            @test occursin("mathjax@3.2.2", page_body)
            @test !occursin(SERVER_TOKEN, page_body)
            @test occursin("sourcebooks_token=$SERVER_TOKEN", HTTP.header(page, "Set-Cookie"))

            snap_resp = server_get("$base/api/sessions/$session_id")
            @test snap_resp.status == 200
            @test HTTP.header(snap_resp, "Content-Type") == "application/msgpack"
            snap = response_msgpack(snap_resp)
            @test snap["id"] == session_id
            @test snap["name"] == "ReactiveProject"
            @test snap["status"] == "ready"
            @test snap["imports"] == ["using TOML"]
            @test snap["import_error"] === nothing
            @test snap["sheet_order"] == ["summary.jl", "inputs.jl", "calculations.jl"]
            @test [s["kind"] for s in snap["sheets"]] == ["summary", "calculation", "calculation"]
            @test all(s -> s["status"] == "ok", snap["sheets"])
            @test length(snap["cells"]) == 9

            weight_cell = snap["cells"]["10000000-0000-4000-8000-000000000003"]
            @test weight_cell["code"] == "weight = 1"
            @test weight_cell["layer"] == "calculation"
            @test weight_cell["status"] == "ok"
            @test weight_cell["folded"] === false
            @test weight_cell["disabled"] === false
            @test weight_cell["metadata"] == Dict{String,Any}()
            @test weight_cell["output"]["mime"] == "text/plain"
            @test weight_cell["output"]["body"] == "1"
            @test weight_cell["runtime_ns"] isa Integer

            entries = Dict(entry["name"] => entry for entry in snap["catalog"])
            @test entries["weight"] == Dict(
                "name" => "weight", "cell" => weight_cell["id"], "sheet" => "inputs.jl",
                "layer" => "calculation", "status" => "ok", "value_type" => string(Int), "preview" => "1",
                "visual_editor" => nothing,
                "editable" => false, "edit_reason" => "This value type has no visual editor.",
            )
            @test entries["headline"]["layer"] == "summary"
            @test entries["headline"]["preview"] == "Total across branches: 17"

            @test server_get("$base/api/sessions/not-a-uuid").status == 400
            @test server_get("$base/api/sessions/$(uuid4())").status == 404
        end

        @testset "print route" begin
            unauth = HTTP.get("$base/print/$session_id"; cookies=false, status_exception=false)
            @test unauth.status == 403

            page = server_get("$base/print/$session_id?sheet=summary.jl&token=$SERVER_TOKEN";
                headers=Pair{String,String}[])
            @test page.status == 200
            @test occursin("text/html", HTTP.header(page, "Content-Type"))
            page_body = response_text(page)
            @test occursin("summary.jl", page_body)
            @test occursin("/assets/print.js", page_body)
            @test occursin("mathjax@3.2.2", page_body)

            all = server_get("$base/print/$session_id")
            @test all.status == 200
            @test occursin("summary.jl", response_text(all))

            calc = server_get("$base/print/$session_id?sheet=inputs.jl")
            @test calc.status == 400
            @test occursin("Only summary sheets", response_text(calc))

            missing = server_get("$base/print/$session_id?sheet=missing.jl")
            @test missing.status == 404

            invalid = server_get("$base/print/not-a-uuid")
            @test invalid.status == 400

            absent = server_get("$base/print/$(uuid4())")
            @test absent.status == 404

            print_root = copy_server_example()
            print_id, running = Sourcebooks.open_session!(state, print_root)
            report_cell_id = uuid4()
            server_apply!(state, print_id, "add_cell", Dict(
                "sheet" => "summary.jl",
                "code" => "squares = [(n=i, square=i^2) for i in 1:25]",
                "cell_id" => string(report_cell_id),
                "metadata" => Dict("width" => "half", "title" => "Squares"),
            ))
            server_apply!(state, print_id, "add_sheet",
                Dict("name" => "appendix.jl", "kind" => "summary"))
            before = response_msgpack(server_get("$base/api/sessions/$print_id"))

            report = server_get("$base/print/$print_id?sheet=summary.jl")
            embedded = match(r"<script type=\"application/octet-stream\" id=\"print-report\">([^<]+)</script>",
                response_text(report))
            data = Sourcebooks.unpack_msgpack(base64decode(embedded[1]))
            sheet = only(data["sheets"])
            @test sheet["name"] == "summary.jl"
            card = only(card for card in sheet["cards"] if card["id"] == string(report_cell_id))
            @test card["metadata"] == Dict("width" => "half", "title" => "Squares")
            @test length(card["output"]["body"]["rows"]) == 25
            @test !card["output"]["body"]["has_more"]
            @test !haskey(card, "code")

            all_report = response_text(server_get("$base/print/$print_id"))
            @test occursin("summary.jl, appendix.jl", all_report)
            after = response_msgpack(server_get("$base/api/sessions/$print_id"))
            @test after["last_saved"] == before["last_saved"]
            @test after["stats"] == before["stats"]

            sheet_path = joinpath(print_root, "src", "summary.jl")
            backup = sheet_path * ".saved"
            ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$print_id"
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
                ws_receive_until(ws, msg -> msg["type"] == "session")
                update = Dict("cell_id" => string(report_cell_id), "code" => "squares = 81")
                mv(sheet_path, backup)
                mkdir(sheet_path)
                try
                    failed = ws_send_action(ws, "update_cell", update)
                    @test failed["type"] == "error"
                    snapshot = Sourcebooks.call_worker_snapshot(running.worker)
                    entries = Dict(entry["name"] => entry for entry in snapshot["catalog"])
                    @test entries["squares"]["preview"] == "81"

                    blocked_print = server_get("$base/print/$print_id?sheet=summary.jl")
                    @test blocked_print.status == 409
                    @test occursin("Save the project before printing", response_text(blocked_print))
                    @test ws_send_action(ws, "restart_project")["type"] == "ack"
                    @test server_get("$base/print/$print_id?sheet=summary.jl").status == 409
                    worker = running.worker
                    Sourcebooks.start_package_job!(state, print_id, running; label="reload",
                        cmd=`$(Base.julia_cmd()) --startup-file=no -e 'exit()'`, restart=true)
                    @test ws_receive_until(ws, msg -> msg["type"] == "pkg_done")["status"] == "error"
                    @test running.worker === worker && Malt.isrunning(worker)
                    @test occursin("Save the project", last(Sourcebooks.package_state_payload(running)["lines"]))
                finally
                    rm(sheet_path)
                    mv(backup, sheet_path)
                end
                @test ws_send_action(ws, "update_cell", update)["type"] == "ack"
                @test server_get("$base/print/$print_id?sheet=summary.jl").status == 200
            end
        end

        @testset "websocket subscribe, cell edits, auto-save, sheets, and imports" begin
            ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
                hello = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                @test hello["type"] == "hello"

                initial = ws_receive_until(ws, msg -> msg["type"] == "session")
                @test initial["session"]["id"] == session_id
                @test initial["session"]["status"] == "ready"

                # Update a cell and confirm reactive recomputation and auto-save on disk.
                ack = ws_send_action(ws, "update_cell", Dict(
                    "cell_id" => "10000000-0000-4000-8000-000000000003",
                    "code" => "weight = 2",
                    "force_run" => true,
                ))
                @test ack["type"] == "ack"
                @test ack["session"]["cells"]["20000000-0000-4000-8000-000000000004"]["output"]["body"] == "22"
                @test ack["session"]["stats"]["cells_evaluated"] == 5
                @test only(entry for entry in ack["session"]["catalog"] if entry["name"] == "weight")["preview"] == "2"

                reloaded = open_project(root)
                @test value(reloaded, :total) == 22

                # Force-running an unchanged cell still evaluates it (Shift+Enter parity).
                rerun = ws_send_action(ws, "update_cell", Dict(
                    "cell_id" => "10000000-0000-4000-8000-000000000003",
                    "code" => "weight = 2",
                    "force_run" => true,
                ))
                @test rerun["type"] == "ack"
                @test rerun["session"]["stats"]["cells_evaluated"] >= 1

                added = ws_send_action(ws, "add_cell", Dict(
                    "sheet" => "calculations.jl",
                    "code" => "doubled = total * 2",
                    "index" => 1,
                ))
                @test added["type"] == "ack"
                new_id = String(added["cell_id"])
                @test added["session"]["cells"][new_id]["layer"] == "calculation"
                @test added["session"]["cells"][new_id]["folded"] === false
                @test added["session"]["cells"][new_id]["output"]["body"] == "44"
                calc_sheet = only(filter(s -> s["name"] == "calculations.jl", added["session"]["sheets"]))
                @test first(calc_sheet["display_order"]) == new_id

                # A trailing semicolon hides the output and keeps the binding.
                silent = ws_send_action(ws, "add_cell", Dict(
                    "sheet" => "calculations.jl",
                    "code" => "silent = 5;",
                    "layer" => "calculation",
                ))
                @test silent["type"] == "ack"
                silent_id = String(silent["cell_id"])
                @test silent["session"]["cells"][silent_id]["status"] == "ok"
                @test silent["session"]["cells"][silent_id]["output"] === nothing
                @test silent["session"]["cells"][silent_id]["definitions"] == ["silent"]
                @test only(entry for entry in silent["session"]["catalog"] if entry["name"] == "silent")["preview"] == "5"
                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => silent_id))["type"] == "ack"

                unchanged_layer = ws_send_action(ws, "update_cell", Dict(
                    "cell_id" => new_id,
                    "layer" => "calculation",
                ))
                @test unchanged_layer["type"] == "ack"
                @test unchanged_layer["session"]["stats"]["cells_evaluated"] == 0

                bad_layer = ws_send_action(ws, "update_cell", Dict(
                    "cell_id" => new_id,
                    "layer" => "summary",
                ))
                @test bad_layer["type"] == "error"
                @test bad_layer["code"] == "invalid_argument"

                # Summary card metadata applies without running cells and reaches the file.
                headline_id = "30000000-0000-4000-8000-000000000002"
                meta = ws_send_action(ws, "update_cell", Dict(
                    "cell_id" => headline_id,
                    "metadata" => Dict("width" => "half", "title" => "Branch totals"),
                ))
                @test meta["type"] == "ack"
                @test meta["session"]["cells"][headline_id]["metadata"] ==
                      Dict("width" => "half", "title" => "Branch totals")
                @test meta["session"]["stats"]["cells_evaluated"] == 0
                summary_text = read(joinpath(root, "src", "summary.jl"), String)
                @test occursin("width = \"half\"", summary_text)
                @test occursin("title = \"Branch totals\"", summary_text)

                bad_width = ws_send_action(ws, "update_cell", Dict(
                    "cell_id" => headline_id,
                    "metadata" => Dict("width" => "wide"),
                ))
                @test bad_width["type"] == "error"
                @test bad_width["code"] == "invalid_argument"
                @test occursin("width", bad_width["message"])

                bad_title = ws_send_action(ws, "update_cell", Dict(
                    "cell_id" => headline_id,
                    "metadata" => Dict("title" => 1),
                ))
                @test bad_title["type"] == "error"
                @test bad_title["code"] == "invalid_argument"
                @test occursin("title", bad_title["message"])

                reopened_meta = open_project(root)
                @test Sourcebooks.get_cell(reopened_meta, UUID(headline_id)).metadata ==
                      Dict("width" => "half", "title" => "Branch totals")

                # Folding runs no code and persists in the cell order footer.
                folded = ws_send_action(ws, "set_folded", Dict("cell_id" => new_id, "folded" => true))
                @test folded["type"] == "ack"
                @test folded["session"]["cells"][new_id]["folded"] === true
                @test folded["session"]["stats"]["cells_evaluated"] == 0
                @test occursin("# ╟─$new_id", read(joinpath(root, "src", "calculations.jl"), String))

                # Disabling comments the cell out on disk.
                disabled = ws_send_action(ws, "set_disabled", Dict("cell_id" => new_id, "disabled" => true))
                @test disabled["type"] == "ack"
                @test disabled["session"]["cells"][new_id]["disabled"] === true
                @test disabled["session"]["cells"][new_id]["status"] == "disabled"
                @test all(entry -> entry["name"] != "doubled", disabled["session"]["catalog"])
                @test occursin("#=╠═╡", read(joinpath(root, "src", "calculations.jl"), String))

                enabled = ws_send_action(ws, "set_disabled", Dict("cell_id" => new_id, "disabled" => false))
                @test enabled["type"] == "ack"
                @test enabled["session"]["cells"][new_id]["status"] == "ok"

                # Reordering within a sheet runs no cells and persists display order.
                moved = ws_send_action(ws, "move_cell", Dict("cell_id" => new_id, "index" => 2))
                @test moved["type"] == "ack"
                calc_sheet = only(filter(s -> s["name"] == "calculations.jl", moved["session"]["sheets"]))
                @test calc_sheet["display_order"][2] == new_id
                @test moved["session"]["stats"]["cells_evaluated"] == 0

                # Run multiple cells in one pass.
                multi = ws_send_action(ws, "run_multiple_cells", Dict(
                    "updates" => [
                        Dict("cell_id" => "10000000-0000-4000-8000-000000000003", "code" => "weight = 3"),
                        Dict("cell_id" => new_id, "code" => "doubled = total * 10"),
                    ],
                ))
                @test multi["type"] == "ack"
                @test multi["session"]["cells"]["20000000-0000-4000-8000-000000000004"]["output"]["body"] == "27"
                @test multi["session"]["cells"][new_id]["output"]["body"] == "270"

                # Delete the added cell.
                deleted = ws_send_action(ws, "delete_cell", Dict("cell_id" => new_id))
                @test deleted["type"] == "ack"
                @test !haskey(deleted["session"]["cells"], new_id)

                # Add Calculation Sheet and Add Summary Sheet, reorder, then delete.
                add_calc = ws_send_action(ws, "add_sheet", Dict("name" => "notes", "kind" => "calculation"))
                @test add_calc["type"] == "ack"
                @test add_calc["sheet"] == "notes.jl"
                @test "notes.jl" in add_calc["session"]["sheet_order"]
                @test isfile(joinpath(root, "src", "notes.jl"))

                add_sum = ws_send_action(ws, "add_sheet", Dict("name" => "report", "kind" => "summary"))
                @test add_sum["type"] == "ack"
                @test add_sum["sheet"] == "report.jl"
                @test Sourcebooks.read_sheet_file(joinpath(root, "src", "report.jl")).kind === :summary

                sum_cell = ws_send_action(ws, "add_cell", Dict("sheet" => "report.jl", "code" => "report_total = total"))
                @test sum_cell["type"] == "ack"
                @test sum_cell["session"]["cells"][String(sum_cell["cell_id"])]["layer"] == "summary"
                @test sum_cell["session"]["cells"][String(sum_cell["cell_id"])]["folded"] === true

                bad_sum = ws_send_action(ws, "add_cell", Dict("sheet" => "report.jl", "code" => "k = 1", "layer" => "calculation"))
                @test bad_sum["type"] == "error"

                # Move sheet without running code.
                moved_sheet = ws_send_action(ws, "move_sheet", Dict("name" => "report.jl", "index" => 1))
                @test moved_sheet["type"] == "ack"
                @test first(moved_sheet["session"]["sheet_order"]) == "report.jl"
                @test moved_sheet["session"]["stats"]["cells_evaluated"] == 0

                # SheetCycleError rejects the edit, preserves valid state, and returns cycle metadata.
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
                @test "inputs.jl" in cycle_err["sheets"]
                @test "notes.jl" in cycle_err["sheets"]
                @test cycle_src["cell_id"] in cycle_err["cells"]
                @test !occursin("loop_back", read(joinpath(root, "src", "inputs.jl"), String))
                snap = response_msgpack(server_get("$base/api/sessions/$session_id"))
                @test snap["cells"] == cycle_src["session"]["cells"]

                # Delete added sheets.
                del_notes = ws_send_action(ws, "delete_sheet", Dict("name" => "notes.jl"))
                @test del_notes["type"] == "ack"
                @test !("notes.jl" in del_notes["session"]["sheet_order"])
                @test !ispath(joinpath(root, "src", "notes.jl"))

                del_report = ws_send_action(ws, "delete_sheet", Dict("name" => "report.jl"))
                @test del_report["type"] == "ack"
                @test !("report.jl" in del_report["session"]["sheet_order"])

                # Module imports drawer updates imports and validates syntax.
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
            end
        end

        @testset "table pages and cross-sheet diagnostics" begin
            ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
                ws_receive_until(ws, msg -> msg["type"] == "session")

                completed = ws_send_action(ws, "complete", Dict("code" => "weig", "pos" => 4))
                @test completed["type"] == "completions"
                @test completed["start"] == 0
                @test completed["stop"] == 4
                @test any(item -> item["label"] == "weight", completed["items"])
                # A completion request is read-only and must not push a snapshot.
                @test !haskey(completed, "session")
                @test ws_send_action(ws, "complete",
                    Dict("code" => "x", "pos" => -1))["code"] == "invalid_argument"

                packages = ws_send_action(ws, "list_packages")
                @test packages["type"] == "packages"
                @test any(entry -> entry["name"] == "TOML", packages["installed"])
                @test !haskey(packages, "session")

                symbols = ws_send_action(ws, "complete_symbols")
                @test symbols["type"] == "symbols"
                @test symbols["latex"]["\\alpha"] == "α"
                @test symbols["latex"]["\\^2"] == "²"
                @test symbols["emoji"]["\\:cat:"] == "🐱"
                @test !haskey(symbols, "session")

                documented_code = "\"\"\"\ndocumented(x)\n\nDouble the input.\n\"\"\"\ndocumented(x) = 2x"
                documented = ws_send_action(ws, "add_cell", Dict(
                    "sheet" => "calculations.jl", "code" => documented_code,
                ))
                documented_id = documented["cell_id"]

                docs = ws_send_action(ws, "docs", Dict("query" => "documented"))
                @test docs["type"] == "docs"
                @test docs["title"] == "documented"
                @test occursin("Double the input.", docs["body"])
                # A doc lookup is read-only and must not push a snapshot.
                @test !haskey(docs, "session")

                keyword_docs = ws_send_action(ws, "docs", Dict("query" => "struct"))
                @test keyword_docs["type"] == "docs"
                @test occursin("struct", keyword_docs["body"])

                missing_docs = ws_send_action(ws, "docs", Dict("query" => "documentd"))
                @test missing_docs["body"] === nothing
                @test "documented" in missing_docs["suggestions"]

                empty_docs = ws_send_action(ws, "docs", Dict("query" => "  "))
                @test empty_docs["type"] == "docs"
                @test empty_docs["body"] === nothing
                @test ws_send_action(ws, "docs", Dict("query" => 1))["code"] == "invalid_argument"

                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => documented_id))["type"] == "ack"

                operators = ws_send_action(ws, "complete", Dict(
                    "code" => "Base.", "pos" => 5, "operators" => true,
                ))
                @test operators["type"] == "completions"
                @test any(item -> item["label"] == "+", operators["items"])
                @test !any(item -> item["label"] == "abs", operators["items"])

                table = ws_send_action(ws, "add_cell", Dict(
                    "sheet" => "calculations.jl", "code" => "(entry = 1:25,)",
                ))
                table_id = table["cell_id"]
                output = table["session"]["cells"][table_id]["output"]
                @test output["mime"] == "application/vnd.sourcebooks.table"
                @test output["body"]["rows"] == [[string(i)] for i in 1:10]
                @test output["body"]["has_more"] === true

                page = ws_send_action(ws, "get_output_page", Dict("cell_id" => table_id, "page" => 2))
                @test !haskey(page, "session")
                @test page["output"]["body"]["rows"] == [[string(i)] for i in 21:25]
                @test page["output"]["body"]["has_more"] === false
                after_page = response_msgpack(server_get("$base/api/sessions/$session_id"))
                @test after_page["last_saved"] == table["session"]["last_saved"]
                @test after_page["stats"] == table["session"]["stats"]
                @test ws_send_action(ws, "get_output_page", Dict("cell_id" => table_id, "page" => -1))["code"] == "invalid_argument"
                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => table_id))["type"] == "ack"

                runtime = ws_send_action(ws, "add_cell", Dict(
                    "sheet" => "inputs.jl", "code" => "broken_input = error(\"No value\")",
                ))
                runtime_id = runtime["cell_id"]
                blocked = ws_send_action(ws, "add_cell", Dict(
                    "sheet" => "calculations.jl", "code" => "broken_result = broken_input + 1",
                ))
                cells = blocked["session"]["cells"]
                @test cells[runtime_id]["error"]["cells"] == [runtime_id]
                @test cells[blocked["cell_id"]]["status"] == "blocked"
                @test cells[blocked["cell_id"]]["error"]["cells"] == [runtime_id]
                entries = Dict(entry["name"] => entry for entry in blocked["session"]["catalog"])
                @test entries["broken_input"]["status"] == "error"
                @test entries["broken_result"]["status"] == "blocked"
                @test all(entries[name]["preview"] === nothing && entries[name]["value_type"] === nothing
                    for name in ("broken_input", "broken_result"))
                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => blocked["cell_id"]))["type"] == "ack"
                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => runtime_id))["type"] == "ack"

                layer = ws_send_action(ws, "add_cell", Dict(
                    "sheet" => "inputs.jl", "code" => "summary_table",
                ))
                layer_id = layer["cell_id"]
                cells = layer["session"]["cells"]
                @test cells[layer_id]["error"]["type"] == "LayerError"
                source = cells[only(cells[layer_id]["error"]["cells"])]
                @test source["sheet"] == "summary.jl"
                @test "summary_table" in source["definitions"]
                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => layer_id))["type"] == "ack"

                parsed = ws_send_action(ws, "add_cell", Dict("sheet" => "inputs.jl", "code" => "broken = ("))
                parsed_id = parsed["cell_id"]
                diagnostic = parsed["session"]["cells"][parsed_id]["error"]
                @test diagnostic["type"] == "CellParseError"
                @test diagnostic["cells"] == [parsed_id]
                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => parsed_id))["type"] == "ack"

                duplicate = ws_send_action(ws, "add_cell", Dict("sheet" => "calculations.jl", "code" => "weight = 10"))
                duplicate_id = duplicate["cell_id"]
                diagnostic = duplicate["session"]["cells"][duplicate_id]["error"]
                @test diagnostic["type"] == "MultipleDefinitionsError"
                @test Set(diagnostic["cells"]) == Set([duplicate_id, "10000000-0000-4000-8000-000000000003"])
                @test ws_send_action(ws, "delete_cell", Dict("cell_id" => duplicate_id))["type"] == "ack"
            end
        end

        @testset "package terminal streams output" begin
            running = Sourcebooks.get_running_session(state, UUID(session_id))
            @test running !== nothing
            ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
                ws_receive_until(ws, msg -> msg["type"] == "session")

                # A second operation is refused while one runs, and a stop keeps
                # the interrupted state.
                sleeper = `$(Base.julia_cmd()) --startup-file=no -e 'sleep(5)'`
                Sourcebooks.start_package_job!(state, UUID(session_id), running;
                    label="sleep", cmd=sleeper)
                @test_throws ArgumentError Sourcebooks.start_package_job!(state,
                    UUID(session_id), running; label="second", cmd=sleeper)
                @test Sourcebooks.stop_package_job!(running)
                stopped = ws_receive_until(ws, msg -> msg["type"] == "pkg_done")
                @test stopped["status"] == "interrupted"
                @test stopped["label"] == "sleep"

                idle = ws_send_action(ws, "cancel_pkg")
                @test idle["type"] == "ack"
                @test idle["cancelled"] === false

                rejected = ws_send_action(ws, "package_operation", Dict("op" => "explode"))
                @test rejected["code"] == "invalid_argument"
                bad_name = ws_send_action(ws, "package_operation",
                    Dict("op" => "add", "names" => ["bad name"]))
                @test bad_name["code"] == "invalid_argument"

                state_before = ws_send_action(ws, "get_pkg_state")
                @test state_before["type"] == "pkg_state"
                @test state_before["status"] == "interrupted"
                @test !haskey(state_before, "session")

                probe_code = "println(\"first line\"); println(stderr, \"second line\"); " *
                    "println(\"\e[31mred line\e[0m\"); print(\"trailing\"); exit(0)"
                probe = `$(Base.julia_cmd()) --startup-file=no --color=yes -e $probe_code`
                Sourcebooks.start_package_job!(state, UUID(session_id), running;
                    label="probe", cmd=probe)

                lines = String[]
                done = nothing
                for _ in 1:100
                    message = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                    if message["type"] == "pkg_output"
                        @test message["label"] == "probe"
                        push!(lines, message["line"])
                    elseif message["type"] == "pkg_done"
                        done = message
                        break
                    end
                end
                @test done !== nothing
                @test done["status"] == "ok"
                @test done["label"] == "probe"
                @test "first line" in lines
                @test "second line" in lines
                @test "trailing" in lines
                @test any(line -> occursin("red line", line) && occursin('\e', line), lines)

                after = ws_send_action(ws, "get_pkg_state")
                @test after["status"] == "ok"
                @test after["lines"] == lines
            end

            # The buffer keeps the newest lines and drops the front.
            counter_code = "for i in 1:2100; println(i); end"
            counter = `$(Base.julia_cmd()) --startup-file=no -e $counter_code`
            Sourcebooks.start_package_job!(state, UUID(session_id), running;
                label="counter", cmd=counter)
            deadline = time() + 120
            while time() < deadline
                Sourcebooks.package_state_payload(running)["status"] == "ok" && break
                sleep(0.05)
            end
            payload = Sourcebooks.package_state_payload(running)
            @test payload["status"] == "ok"
            @test length(payload["lines"]) == Sourcebooks.PKG_OUTPUT_LIMIT
            @test payload["lines"][end] == "2100"
        end

        @testset "session broadcast and shutdown notification" begin
            ws_url = "ws://127.0.0.1:$(state.port)/ws"
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws1
                Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws1))
                sub1 = ws_send_action(ws1, "subscribe", Dict("session_id" => session_id))
                @test sub1["type"] == "session"

                HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws2
                    Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws2))
                    sub2 = ws_send_action(ws2, "subscribe", Dict("session_id" => session_id))
                    @test sub2["type"] == "session"

                    folded = ws_send_action(ws1, "set_folded", Dict(
                        "cell_id" => "10000000-0000-4000-8000-000000000003",
                        "folded" => true,
                    ))
                    @test folded["type"] == "ack"
                    pushed = ws_receive_until(ws2, msg -> msg["type"] == "session")
                    @test pushed["session"]["cells"]["10000000-0000-4000-8000-000000000003"]["folded"] === true

                    invalid = ws_send_action(ws1, "rename_sheet", Dict(
                        "name" => "summary.jl",
                        "new_name" => "inputs",
                    ))
                    @test invalid["type"] == "error"
                    @test invalid["code"] == "invalid_argument"

                    ack = ws_send_action(ws1, "rename_sheet", Dict(
                        "name" => "summary.jl",
                        "new_name" => " Overview ",
                    ))
                    @test ack["type"] == "ack"
                    @test ack["sheet"] == "Overview.jl"
                    @test ack["session"]["sheet_order"] == ["Overview.jl", "inputs.jl", "calculations.jl"]
                    @test first(ack["session"]["sheets"])["kind"] == "summary"
                    @test ack["session"]["cells"]["30000000-0000-4000-8000-000000000002"]["sheet"] == "Overview.jl"
                    @test !ispath(joinpath(root, "src", "summary.jl"))
                    @test isfile(joinpath(root, "src", "Overview.jl"))

                    pushed = ws_receive_until(ws2, msg -> msg["type"] == "session")
                    @test pushed["session"]["sheet_order"] == ack["session"]["sheet_order"]

                    close_resp = server_post(base * "/api/sessions/$session_id/close", SERVER_TOKEN)
                    @test close_resp.status == 200
                    closed_msg = ws_receive_until(ws2, msg -> msg["type"] == "session_closed")
                    @test closed_msg["session_id"] == session_id
                end
            end
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: add_cell restores deleted cell state" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        id, _ = Sourcebooks.open_session!(state, root)
        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$id"
        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")

            cell_id = string(uuid4())
            added = ws_send_action(ws, "add_cell", Dict(
                "cell_id" => cell_id,
                "sheet" => "summary.jl",
                "code" => "restored = 1",
                "layer" => "summary",
                "folded" => true,
                "disabled" => true,
                "metadata" => Dict("width" => "half", "title" => "Restored"),
                "index" => 1,
            ))
            @test added["type"] == "ack"
            cell = added["session"]["cells"][cell_id]
            @test cell["disabled"] === true
            @test cell["folded"] === true
            @test cell["metadata"] == Dict("width" => "half", "title" => "Restored")
            @test cell["status"] == "disabled"
            sheet = only(filter(s -> s["name"] == "summary.jl", added["session"]["sheets"]))
            @test first(sheet["display_order"]) == cell_id
            @test added["session"]["stats"]["cells_evaluated"] == 0

            bad = ws_send_action(ws, "add_cell", Dict(
                "sheet" => "summary.jl",
                "code" => "bad_width = 1",
                "metadata" => Dict("width" => "wide"),
            ))
            @test bad["type"] == "error"
            @test bad["code"] == "invalid_argument"

            sheet_name = ws_send_action(ws, "add_sheet", Dict("name" => "undo_positions"))["sheet"]
            cells = [ws_send_action(ws, "add_cell", Dict("sheet" => sheet_name))["cell_id"] for _ in 1:3]
            for cell_id in cells[1:2]
                ws_send_action(ws, "delete_cell", Dict("cell_id" => cell_id))
            end

            restore = Dict(
                "sheet" => sheet_name,
                "cell_id" => cells[2],
                "restore_position" => Dict(
                    "index" => 2,
                    "previous_cell_id" => cells[1],
                    "next_cell_id" => cells[3],
                ),
            )
            restored = ws_send_action(ws, "add_cell", restore)
            sheet = only(filter(s -> s["name"] == sheet_name, restored["session"]["sheets"]))
            @test sheet["display_order"] == cells[2:3]

            for cell_id in cells[2:3]
                ws_send_action(ws, "delete_cell", Dict("cell_id" => cell_id))
            end
            restored = ws_send_action(ws, "add_cell", restore)
            sheet = only(filter(s -> s["name"] == sheet_name, restored["session"]["sheets"]))
            @test sheet["display_order"] == [cells[2]]
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: protocol revision frames" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        id, _ = Sourcebooks.open_session!(state, root)
        session_id = string(id)
        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
        revision = nothing

        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            initial = ws_receive_until(ws, msg -> msg["type"] == "session")
            @test initial["kind"] == "structural"
            @test initial["session"]["version"] == initial["version"]
            snapshot = response_msgpack(server_get("$base/api/sessions/$session_id"))
            @test initial["session"]["cells"] == snapshot["cells"]

            before_ids = Set(keys(initial["session"]["cells"]))
            added = ws_send_action(ws, "add_cell", Dict(
                "sheet" => "calculations.jl",
                "code" => "frame_test = 1",
            ))
            @test added["kind"] == "structural"
            @test added["version"] == initial["version"] + 1
            @test added["seq"] > initial["seq"]
            new_id = String(added["cell_id"])
            @test Set(keys(added["session"]["cells"])) == push!(before_ids, new_id)

            # A code edit changes values, not structure. The patch carries only
            # the cell that ran and names the source it belongs to.
            value = ws_send_action(ws, "update_cell", Dict(
                "cell_id" => new_id,
                "code" => "frame_test = 2",
                "force_run" => true,
            ))
            @test value["kind"] == "value"
            @test value["version"] == added["version"]
            @test haskey(value["session"]["cells"], new_id)
            @test value["session"]["cells"][new_id]["source_hash"] ==
                  Sourcebooks.source_hash("frame_test = 2")
            @test value["session"]["cells"][new_id]["output"]["body"] == "2"
            @test !haskey(value["session"], "sheet_order")

            # Folding runs nothing and changes no output, so it uses a status
            # frame that leaves the rendered output in place.
            folded = ws_send_action(ws, "set_folded", Dict(
                "cell_id" => new_id,
                "folded" => true,
            ))
            @test folded["kind"] == "status"
            @test !haskey(folded["session"]["cells"][new_id], "output")
            @test folded["session"]["cells"][new_id]["folded"] === true

            providers = [ws_send_action(ws, "add_cell", Dict(
                "sheet" => "calculations.jl",
                "code" => "duplicate_frame_binding = $i",
            ))["cell_id"] for i in 1:3]
            diagnostics = ws_send_action(ws, "update_cell", Dict(
                "cell_id" => last(providers),
                "code" => "distinct_frame_binding = 3",
            ))
            unchanged_code = get(diagnostics["session"]["cells"], first(providers), nothing)
            @test unchanged_code !== nothing
            if unchanged_code !== nothing
                @test Set(unchanged_code["error"]["cells"]) == Set(providers[1:2])
            end

            revision = (version=diagnostics["version"], seq=diagnostics["seq"])
        end

        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            @test ws_send_action(ws, "set_layout", Dict("layout" => "{}"))["layout_version"] == 1
        end

        # A reconnecting page that already holds this revision skips a render.
        sync_url = "$ws_url&since_version=$(revision.version)&since_seq=$(revision.seq)"
        HTTP.WebSockets.open(sync_url; headers=ws_headers) do ws
            hello = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            @test hello["type"] == "hello"
            synced = ws_receive_until(ws, msg -> msg["type"] == "session_synced")
            @test synced["version"] == revision.version
            @test synced["seq"] == revision.seq
            @test get(synced, "layout", nothing) == "{}"
            @test get(synced, "layout_version", nothing) == 1
        end

        # A page that missed a revision gets the full snapshot instead.
        stale_url = "$ws_url&since_version=$(revision.version)&since_seq=0"
        HTTP.WebSockets.open(stale_url; headers=ws_headers) do ws
            Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            full = ws_receive_until(ws, msg -> msg["type"] == "session")
            @test full["kind"] == "structural"
            @test full["seq"] == revision.seq
        end

        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            path = joinpath(root, "src", "calculations.jl")
            mv(path, path * ".backup")
            mkdir(path)
            try
                request = Dict(
                    "type" => "add_cell",
                    "request_id" => "failed-save",
                    "sheet" => "calculations.jl",
                    "code" => "unsaved_frame_binding = 1",
                )
                HTTP.WebSockets.send(ws, Sourcebooks.pack_msgpack(request))
                failed = ws_receive_until(ws, msg -> begin
                    @test msg["type"] != "session"
                    get(msg, "request_id", nothing) == "failed-save"
                end)
                @test failed["type"] == "error"
            finally
                rm(path)
                mv(path * ".backup", path)
            end
        end

        HTTP.WebSockets.open(sync_url; headers=ws_headers) do ws
            reply = ws_receive_until(ws, msg -> msg["type"] in ("session", "session_synced"))
            @test reply["seq"] == revision.seq + 1
            @test reply["version"] == revision.version + 1
            cells = get(get(reply, "session", Dict()), "cells", Dict())
            @test any(cell -> cell["code"] == "unsaved_frame_binding = 1", values(cells))
        end

        interrupted_url = "$ws_url&since_version=$(revision.version + 1)&since_seq=$(revision.seq + 1)"
        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            reply = ws_send_action(ws, "add_cell", Dict("sheet" => "calculations.jl",
                "code" => "throw(InterruptException())"))
            @test reply["code"] == "interrupted"
        end
        HTTP.WebSockets.open(interrupted_url; headers=ws_headers) do ws
            reply = ws_receive_until(ws, msg -> msg["type"] in ("session", "session_synced"))
            @test reply["seq"] == revision.seq + 2
            @test any(cell -> cell["code"] == "throw(InterruptException())" && cell["status"] == "error",
                values(reply["session"]["cells"]))
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: cell logs in the editor payload" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        id, _ = Sourcebooks.open_session!(state, root)
        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$id"
        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")

            added = ws_send_action(ws, "add_cell", Dict(
                "sheet" => "calculations.jl",
                "code" => "begin; @warn \"careful\"; log_test = 1; end",
            ))
            cell_id = String(added["cell_id"])
            logs = added["session"]["cells"][cell_id]["logs"]
            @test length(logs) == 1
            @test logs[1]["level"] == "warn"
            @test logs[1]["message"] == "careful"
            @test logs[1]["time"] isa Real

            updated = ws_send_action(ws, "update_cell", Dict(
                "cell_id" => cell_id,
                "code" => "begin; @info \"new\"; log_test = 2; end",
                "force_run" => true,
            ))
            @test [log["message"] for log in updated["session"]["cells"][cell_id]["logs"]] ==
                  ["new"]
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: edit summary width without rewriting existing metadata" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    root = copy_server_example()
    headline_id = "30000000-0000-4000-8000-000000000002"
    path = joinpath(root, "src", "summary.jl")
    write(path, replace(read(path, String), "# ╔═╡ $headline_id\n" => """
        # ╔═╡ $headline_id
        # ╠═╡ width = "wide"
        # ╠═╡ title = 12
        # ╠═╡ dates = [2026-12-08]
        # ╠═╡ time = 12:30:00
        # ╠═╡ serial = 9007199254740993
        """))
    try
        id, running = Sourcebooks.open_session!(state, root)
        response = server_get("$base/api/sessions/$id")
        @test response.status == 200
        metadata = response_msgpack(response)["cells"][headline_id]["metadata"]
        @test metadata["dates"] == ["2026-12-08"]
        @test metadata["time"] == string(Time(12, 30))

        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$id"
        HTTP.WebSockets.open(ws_url; headers=cookie_headers()) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            invalid = ws_send_action(ws, "update_cell", Dict(
                "cell_id" => headline_id, "metadata_patch" => Dict("extra" => nothing),
            ))
            @test invalid["type"] == "error"
            @test invalid["code"] == "invalid_argument"
            @test !haskey(running.payload["cells"][headline_id]["metadata"], "extra")

            updated = ws_send_action(ws, "update_cell", Dict(
                "cell_id" => headline_id, "metadata_patch" => Dict("width" => "third"),
            ))
            @test updated["type"] == "ack"
            @test updated["session"]["stats"]["cells_evaluated"] == 0
        end

        reopened = open_project(root)
        @test Sourcebooks.get_cell(reopened, UUID(headline_id)).metadata == Dict(
            "width" => "third", "title" => 12, "dates" => [Date(2026, 12, 8)],
            "time" => Time(12, 30), "serial" => 9007199254740993,
        )
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: layout storage and set_layout action" tags=[:server, :slow] setup=[ServerSetup] begin
    state, config = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    ws_url = "ws://127.0.0.1:$(state.port)/ws"
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        @testset "read and write the layout file" begin
            root = mktempdir()
            path = Sourcebooks.layout_path(config, root)
            @test Sourcebooks.read_layout(config, root) === nothing
            @test !isfile(path)

            body = "{\"version\":1,\"toolAreas\":{}}"
            Sourcebooks.write_layout(config, root, body)
            @test isfile(path)
            @test Sourcebooks.read_layout(config, root) == body

            large = repeat("x", Sourcebooks.MAX_LAYOUT_BYTES + 1)
            @test_throws ArgumentError Sourcebooks.write_layout(config, root, large)

            write(path, large)
            @test Sourcebooks.read_layout(config, root) === nothing

            write(path, "{not json")
            @test Sourcebooks.read_layout(config, root) == "{not json"
        end

        @testset "websocket set_layout broadcasts and persists" begin
            root = copy_server_example()
            open_resp = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
            @test open_resp.status == 200
            session_id = String(response_msgpack(open_resp)["session"]["id"])
            project_src = joinpath(root, "src")
            before = Dict(
                name => read(joinpath(project_src, name))
                for name in readdir(project_src)
            )
            path = Sourcebooks.layout_path(config, root)

            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws1
                @test Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws1))["type"] == "hello"
                first_sub = ws_send_action(ws1, "subscribe", Dict("session_id" => session_id))
                @test first_sub["session"]["layout"] === nothing
                @test first_sub["session"]["layout_version"] == 0

                HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws2
                    @test Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws2))["type"] == "hello"
                    ws_send_action(ws2, "subscribe", Dict("session_id" => session_id))

                    body = "{\"version\":1,\"toolAreas\":{\"left\":[{\"size\":300,\"tools\":[\"explorer\",\"plugin.tool\"],\"active\":\"explorer\",\"visible\":true}]}}"
                    ack = ws_send_action(ws1, "set_layout", Dict("layout" => body))
                    @test ack["type"] == "ack"
                    @test ack["layout_version"] == 1
                    @test !haskey(ack, "session")
                    @test ack["warning"] === nothing

                    pushed = ws_receive_until(ws2, msg -> msg["type"] == "layout")
                    @test pushed["layout"] == body
                    @test pushed["layout_version"] == 1

                    @test isfile(path)
                    @test Sourcebooks.read_layout(config, root) == body

                    reloaded = ws_send_action(ws2, "subscribe", Dict("session_id" => session_id))
                    @test reloaded["session"]["layout"] == body
                    @test reloaded["session"]["layout_version"] == 1

                    large = ws_send_action(ws1, "set_layout", Dict(
                        "layout" => repeat("x", Sourcebooks.MAX_LAYOUT_BYTES + 1),
                    ))
                    @test large["type"] == "error"
                    @test large["code"] == "invalid_argument"

                    missing = ws_send_action(ws1, "set_layout", Dict{String,Any}())
                    @test missing["type"] == "error"
                    @test missing["code"] == "invalid_argument"

                    # A state directory that cannot be written keeps the layout
                    # in memory instead of failing the request.
                    state_dir = dirname(path)
                    rm(state_dir; recursive=true, force=true)
                    mkpath(dirname(state_dir))
                    write(state_dir, "blocked")
                    fallback = ws_send_action(ws1, "set_layout", Dict("layout" => "{\"version\":1}"))
                    @test fallback["type"] == "ack"
                    @test occursin("could not be saved", fallback["warning"])
                    @test ws_send_action(ws2, "subscribe", Dict("session_id" => session_id))["session"]["layout"] == "{\"version\":1}"
                end
            end

            # Layout writes never touch the project files.
            after = Dict(
                name => read(joinpath(project_src, name))
                for name in readdir(project_src)
            )
            @test after == before
            @test !ispath(joinpath(root, ".sourcebooks.user"))

            @test server_post(base * "/api/sessions/$session_id/close", SERVER_TOKEN).status == 200
        end

        @testset "a malformed layout file does not block open" begin
            root = copy_server_example()
            path = Sourcebooks.layout_path(config, root)
            mkpath(dirname(path))
            write(path, "{oops")
            open_resp = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
            @test open_resp.status == 200
            session_id = String(response_msgpack(open_resp)["session"]["id"])
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
                Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                sub = ws_send_action(ws, "subscribe", Dict("session_id" => session_id))
                @test sub["session"]["layout"] == "{oops"
            end
            @test server_post(base * "/api/sessions/$session_id/close", SERVER_TOKEN).status == 200
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: project files and read-only text" tags=[:server, :slow] setup=[ServerSetup] begin
    function tree_paths(node)
        paths = String[node["path"]]
        for child in get(node, "children", Any[])
            append!(paths, tree_paths(child))
        end
        return paths
    end

    @testset "project tree helpers" begin
        root = mktempdir()
        write(joinpath(root, "Project.toml"), "name = \"TreeBook\"\n")
        write(joinpath(root, "README.md"), "# Tree\n")
        mkpath(joinpath(root, "src"))
        write(joinpath(root, "src", "sheet1.jl"), "x = 1\n")
        mkpath(joinpath(root, ".git"))
        write(joinpath(root, ".git", "config"), "hidden\n")
        mkpath(joinpath(root, ".sourcebooks.user"))
        write(joinpath(root, ".sourcebooks.user", "layout.json"), "{}")
        mkpath(joinpath(root, "node_modules", "pkg"))
        write(joinpath(root, "node_modules", "pkg", "index.js"), "hidden\n")
        write(joinpath(root, "venv"), "A regular file\n")
        write(joinpath(root, "binary.dat"), UInt8[0x61, 0x00, 0x62])
        write(joinpath(root, "invalid.txt"), UInt8[0x61, 0xff, 0x62])
        write(joinpath(root, "large.txt"), repeat("x", 64))

        listing = Sourcebooks.project_file_tree(root)
        paths = tree_paths(listing["tree"])
        @test "README.md" in paths
        @test "src" in paths
        @test "src/sheet1.jl" in paths
        @test "venv" in paths
        @test ".git" ∉ paths
        @test ".sourcebooks.user" ∉ paths
        @test "node_modules" ∉ paths
        @test listing["truncated"] === false
        children = listing["tree"]["children"]
        @test children[1]["kind"] == "dir"
        @test children[end]["kind"] == "file"

        capped = Sourcebooks.project_file_tree(root; limit=2)
        @test capped["truncated"] === true
        @test length(capped["tree"]["children"]) == 1

        @test_throws ArgumentError Sourcebooks.safe_project_path(root, "../outside")
        @test_throws ArgumentError Sourcebooks.safe_project_path(root, "/etc/passwd")
        @test_throws ArgumentError Sourcebooks.safe_project_path(root, "src/../README.md")

        payload = Sourcebooks.read_text_file_payload(root, "README.md")
        @test payload["text"] == "# Tree\n"
        @test payload["binary"] === false
        @test payload["truncated"] === false
        @test payload["invalid_utf8"] === false
        write(joinpath(root, "replacement.md"), "# Tree\n")
        mv(joinpath(root, "replacement.md"), joinpath(root, "README.md"); force=true)
        @test haskey(payload, "revision")
        @test Sourcebooks.read_text_file_payload(root, "README.md")["revision"] != get(payload, "revision", nothing)

        binary = Sourcebooks.read_text_file_payload(root, "binary.dat")
        @test binary["binary"] === true
        @test binary["text"] == ""

        capped_text = Sourcebooks.read_text_file_payload(root, "large.txt"; limit=8)
        @test capped_text["truncated"] === true
        @test length(capped_text["text"]) == 8

        write(joinpath(root, "unicode.txt"), repeat("x", Sourcebooks.MAX_TEXT_BYTES - 1) * "界")
        capped_unicode = Sourcebooks.read_text_file_payload(root, "unicode.txt")
        @test capped_unicode["truncated"] === true
        @test capped_unicode["invalid_utf8"] === false
        @test ncodeunits(capped_unicode["text"]) == Sourcebooks.MAX_TEXT_BYTES - 1

        write(joinpath(root, "invalid-tail.txt"), UInt8[0x61, 0xe0, 0x80, 0x62])
        invalid_tail = Sourcebooks.read_text_file_payload(root, "invalid-tail.txt"; limit=3)
        @test invalid_tail["truncated"] === true
        @test invalid_tail["invalid_utf8"] === true

        invalid = Sourcebooks.read_text_file_payload(root, "invalid.txt")
        @test invalid["invalid_utf8"] === true
        @test invalid["text"] == "a\ufffdb"

        if !Sys.iswindows()
            write(joinpath(root, "src\\sheet1.jl"), "A literal backslash\n")
            @test "src\\sheet1.jl" in tree_paths(Sourcebooks.project_file_tree(root)["tree"])
            @test Sourcebooks.read_text_file_payload(root, "src\\sheet1.jl")["text"] == "A literal backslash\n"

            mktempdir() do links
                symlink(root, joinpath(links, "project"))
                symlink(joinpath(root, "README.md"), joinpath(root, "file-link"))
                symlink(joinpath(root, "src"), joinpath(root, "dir-link"))
                @test_throws ArgumentError Sourcebooks.read_text_file_payload(root, "file-link")
                @test_throws ArgumentError Sourcebooks.read_text_file_payload(root, "dir-link/sheet1.jl")
                @test_throws ArgumentError Sourcebooks.safe_project_path(root, "dir-link/sheet1.jl")
                linked_listing = Sourcebooks.project_file_tree(joinpath(links, "project"))
                linked_paths = tree_paths(linked_listing["tree"])
                @test "src/sheet1.jl" in linked_paths
                @test "dir-link" ∉ linked_paths
                @test "file-link" ∉ linked_paths
            end
        end
    end

    state, _ = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    ws_url = "ws://127.0.0.1:$(state.port)/ws"
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        write(joinpath(root, "notes.md"), "# Notes\n")
        open_resp = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
        @test open_resp.status == 200
        session_id = String(response_msgpack(open_resp)["session"]["id"])

        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
            ws_send_action(ws, "subscribe", Dict("session_id" => session_id))

            listing = ws_send_action(ws, "list_project_files")
            @test listing["type"] == "project_files"
            @test "notes.md" in tree_paths(listing["tree"])
            @test ".git" ∉ tree_paths(listing["tree"])

            file = ws_send_action(ws, "read_text_file", Dict("path" => "notes.md"))
            @test file["type"] == "text_file"
            @test file["text"] == "# Notes\n"
            @test file["path"] == "notes.md"

            escaped = ws_send_action(ws, "read_text_file", Dict("path" => "../notes.md"))
            @test escaped["type"] == "error"
            @test escaped["code"] == "invalid_argument"

            absolute = ws_send_action(ws, "read_text_file", Dict("path" => "/etc/passwd"))
            @test absolute["type"] == "error"
            @test absolute["code"] == "invalid_argument"

            missing = ws_send_action(ws, "read_text_file", Dict("path" => "missing.md"))
            @test missing["type"] == "error"
            @test missing["code"] == "invalid_argument"

            before = Dict(
                name => read(joinpath(root, "src", name))
                for name in readdir(joinpath(root, "src"))
            )
            ws_send_action(ws, "read_text_file", Dict("path" => "src/sheet1.jl"))
            after = Dict(
                name => read(joinpath(root, "src", name))
                for name in readdir(joinpath(root, "src"))
            )
            @test after == before
        end

        @test server_post(base * "/api/sessions/$session_id/close", SERVER_TOKEN).status == 200
    finally
        Sourcebooks.stop_server!(state)
    end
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
    base = "http://127.0.0.1:$(state.port)"
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    running1 = nothing
    running2 = nothing
    try
        root1 = copy_server_example()
        root2 = copy_server_example()
        id1, running1 = Sourcebooks.open_session!(state, root1)
        id2, running2 = Sourcebooks.open_session!(state, root2)
        session1 = string(id1)
        session2 = string(id2)

        # Two projects run in two different processes.
        @test running1.worker !== running2.worker
        @test Sourcebooks.call_worker_ping(running1.worker) !=
              Sourcebooks.call_worker_ping(running2.worker)

        # Use the editor path so this test includes the server's locks.
        worker1 = running1.worker
        marker = joinpath(root1, "entered")
        busy = @async try
            server_apply!(state, id1, "update_cell", Dict(
                "cell_id" => "10000000-0000-4000-8000-000000000003",
                "code" => "weight = begin; touch($(repr(marker))); while true; end; end",
            ))
        catch err
            err
        end
        @test timedwait(() -> isfile(marker), 30) == :ok
        home = @async server_get("$base/api/home")
        try
            @test timedwait(() -> istaskdone(home), 5) == :ok
        finally
            istaskdone(home) || kill(worker1, Base.SIGKILL)
        end
        @test fetch(home).status == 200
        ws_url2 = "ws://127.0.0.1:$(state.port)/ws?session_id=$session2"
        HTTP.WebSockets.open(ws_url2; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            reply = ws_send_action(ws, "set_folded", Dict(
                "cell_id" => "10000000-0000-4000-8000-000000000003",
                "folded" => true,
            ))
            @test reply["type"] == "ack"
            @test server_get("$base/api/home").status == 200
        end

        # A hard kill leaves the server up. Project 1 reports the loss, then
        # recovers on the restart action.
        Malt.isrunning(worker1) && kill(worker1, Base.SIGKILL)
        @test fetch(busy) isa Sourcebooks.WorkerLostError
        ws_url1 = "ws://127.0.0.1:$(state.port)/ws?session_id=$session1"
        HTTP.WebSockets.open(ws_url1; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            lost = ws_send_action(ws, "set_folded", Dict(
                "cell_id" => "10000000-0000-4000-8000-000000000003",
                "folded" => false,
            ))
            @test lost["type"] == "error"
            @test lost["code"] == "worker_lost"

            recovered = ws_send_action(ws, "restart_project")
            @test recovered["type"] == "ack"
            @test recovered["kind"] == "structural"
            @test recovered["session"]["status"] == "ready"
            @test length(recovered["session"]["cells"]) == 9
            @test running1.worker !== nothing
            @test Sourcebooks.worker_alive(running1.worker)
        end

        # Project 2 never noticed.
        snap2 = response_msgpack(server_get("$base/api/sessions/$session2"))
        @test snap2["status"] == "ready"

        # A package change reopens the project in a fresh worker with the same
        # session id.
        sheet_path = joinpath(root2, "src", "inputs.jl")
        entered = joinpath(root2, "reloading")
        release = joinpath(root2, "continue")
        gate = "weight = begin\n    touch($(repr(entered)))\n    while !isfile($(repr(release)))\n        sleep(0.02)\n    end\n    1\nend"
        write(sheet_path, replace(read(sheet_path, String), "weight = 1" => gate))
        Sourcebooks.start_package_job!(state, id2, running2; label="reload",
            cmd=`$(Base.julia_cmd()) --startup-file=no -e 'exit()'`, restart=true)
        @test timedwait(() -> isfile(entered), 45) == :ok
        @test Sourcebooks.package_state_payload(running2)["status"] == "running"
        cell_id = "10000000-0000-4000-8000-000000000003"
        edit = @async server_apply!(state, id2, "set_folded", Dict("cell_id" => cell_id, "folded" => false))
        yield()
        touch(release)
        fetch(edit)
        @test timedwait(() -> Sourcebooks.package_state_payload(running2)["status"] == "ok", 15) == :ok
        @test !running2.payload["cells"][cell_id]["folded"]
        @test !Sourcebooks.call_worker_snapshot(running2.worker)["cells"][cell_id]["folded"]
        @test running2.payload["id"] == session2
        @test running2.payload["status"] == "ready"

        # Closing a project stops its worker.
        worker2 = running2.worker
        @test Sourcebooks.close_session!(state, id2)
        @test !Malt.isrunning(worker2)

        # Server shutdown stops the remaining worker.
        worker1 = running1.worker
        Sourcebooks.stop_server!(state)
        @test !Malt.isrunning(worker1)
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: shutdown during project open" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    root = copy_server_example()
    sheet = joinpath(root, "src", "inputs.jl")
    entered = joinpath(root, "entered")
    release = joinpath(root, "release")
    gate = "weight = begin\n    touch($(repr(entered)))\n    while !isfile($(repr(release)))\n        sleep(0.02)\n    end\n    1\nend"
    write(sheet, replace(read(sheet, String), "weight = 1" => gate))
    try
        opening = @async Sourcebooks.open_session!(state, root)
        @test timedwait(() -> isfile(entered), 45) == :ok
        duplicate = @async Sourcebooks.open_session!(state, root)
        other = @async Sourcebooks.open_session!(state, copy_server_example())
        try
            @test timedwait(() -> istaskdone(other), 45) == :ok
        finally
            istaskdone(other) || touch(release)
        end
        _, live = fetch(other)
        @test !istaskdone(duplicate)
        pending_worker = state.opening[realpath(root)].starting
        live_worker = live.worker
        Sourcebooks.stop_server!(state)
        @test !Malt.isrunning(live_worker) && !Malt.isrunning(pending_worker)
        @test_throws TaskFailedException fetch(opening)
        @test_throws TaskFailedException fetch(duplicate)
        @test isempty(state.sessions) && isempty(state.opening)
    finally
        touch(release)
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: restart project action" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        id, running = Sourcebooks.open_session!(state, root)
        session_id = string(id)
        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            before = response_msgpack(server_get("$base/api/sessions/$session_id"))
            sheet_path = joinpath(root, "src", "inputs.jl")
            saved = read(sheet_path, String) * "\n# External edit.\n"
            write(sheet_path, saved)
            reply = ws_send_action(ws, "restart_project")
            @test reply["type"] == "ack"
            @test read(sheet_path, String) == saved
            @test !haskey(reply, "wait_seconds")
            @test reply["session"]["id"] == session_id
            @test reply["session"]["last_saved"] == before["last_saved"]
            @test reply["session"]["stats"]["cells_evaluated"] > 0
            for cell in values(reply["session"]["cells"])
                cell["status"] == "ok" && @test cell["runtime_ns"] !== nothing
            end

            held = Channel{Nothing}(1)
            holder = @async lock(running.worker_lock) do
                put!(held, nothing)
                sleep(0.6)
            end
            take!(held)
            started = time_ns()
            waited = ws_send_action(ws, "restart_project")
            elapsed = (time_ns() - started) / 1e9
            wait(holder)
            @test waited["type"] == "ack"
            @test haskey(waited, "wait_seconds")
            @test waited["wait_seconds"] >= 0.4
            @test elapsed >= 0.4

            ws_send_action(ws, "add_cell", Dict("sheet" => "calculations.jl", "code" => "slow_restart = sleep(0.35)"))
            uncontended = ws_send_action(ws, "restart_project")
            @test uncontended["type"] == "ack"
            @test !haskey(uncontended, "wait_seconds")
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: worker snapshots render workbook HTML once per cell run" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = mktempdir()
        new_project(root; name="RenderWorkbook", imports=String[])
        id, running = Sourcebooks.open_session!(state, root)
        url = "http://127.0.0.1:$(state.port)/api/sessions/$id"
        _, fixture = server_apply!(state, id, "add_cell", Dict(
            "sheet" => "sheet1.jl",
            "code" => """
                begin
                    mutable struct WorkbookHTML
                        renders::Int
                    end
                    Base.show(io::IO, ::WorkbookHTML) = print(io, "workbook preview")
                    function Base.show(io::IO, ::MIME"text/html", value::WorkbookHTML)
                        value.renders += 1
                        print(io, "<b>", value.renders, "</b>")
                    end
                    shared_preview = WorkbookHTML(0)
                end;
                """,
        ))
        code = "preview = shared_preview"
        _, added = server_apply!(state, id, "add_cell", Dict("sheet" => "sheet1.jl", "code" => code))
        cell_id = added["cell_id"]
        initial = response_msgpack(server_get(url))
        output = initial["cells"][cell_id]["output"]
        @test output == Dict("mime" => "text/html", "body" => "<b>1</b>")
        entry = only(filter(entry -> entry["name"] == "preview", initial["catalog"]))
        @test endswith(entry["value_type"], "WorkbookHTML")
        @test entry["preview"] == "workbook preview"

        fold, _ = server_apply!(state, id, "set_folded", Dict("cell_id" => fixture["cell_id"], "folded" => true))
        @test fold.session["stats"]["cells_evaluated"] == 0
        @test fold.kind == "status"
        @test only(keys(fold.session["cells"])) == fixture["cell_id"]
        @test response_msgpack(server_get(url))["cells"][cell_id]["output"] == output
        @test Sourcebooks.call_worker_snapshot(running.worker)["cells"][cell_id]["output"] == output

        # The cell returns the same object on every run. Each run needs a new render.
        rerun, _ = server_apply!(state, id, "update_cell", Dict("cell_id" => cell_id, "force_run" => true))
        @test rerun.session["cells"][cell_id]["output"]["body"] == "<b>2</b>"
        hidden, _ = server_apply!(state, id, "update_cell", Dict("cell_id" => cell_id, "code" => code * ";"))
        @test hidden.session["cells"][cell_id]["output"] === nothing
        shown, _ = server_apply!(state, id, "update_cell", Dict("cell_id" => cell_id, "code" => code))
        @test shown.session["cells"][cell_id]["output"]["body"] == "<b>3</b>"

        @test_throws Sourcebooks.WorkerActionError server_apply!(state, id, "add_cell",
            Dict("sheet" => "sheet1.jl", "code" => "throw(InterruptException())"))
        interrupted = response_msgpack(server_get(url))
        @test interrupted["cells"][cell_id]["output"] == shown.session["cells"][cell_id]["output"]
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: worker snapshots cache catalog previews by binding" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = mktempdir()
        new_project(root; name="CatalogCache", imports=String[])
        id, running = Sourcebooks.open_session!(state, root)
        url = "http://127.0.0.1:$(state.port)/api/sessions/$id"
        _, fixture = server_apply!(state, id, "add_cell", Dict(
            "sheet" => "sheet1.jl",
            "code" => """
                begin
                    mutable struct CatalogCount
                        renders::Int
                    end
                    function Base.show(io::IO, value::CatalogCount)
                        value.renders += 1
                        print(io, "renders ", value.renders)
                    end
                    counted = CatalogCount(0)
                end;
                """,
        ))
        initial = response_msgpack(server_get(url))
        preview = entry -> only(filter(item -> item["name"] == "counted", entry["catalog"]))["preview"]
        @test preview(initial) == "renders 1"
        @test preview(response_msgpack(server_get(url))) == "renders 1"
        @test preview(Sourcebooks.call_worker_snapshot(running.worker)) == "renders 1"

        edited, _ = server_apply!(state, id, "update_cell", Dict(
            "cell_id" => fixture["cell_id"],
            "code" => "counted = \"changed\"",
        ))
        @test preview(edited.session) == "changed"
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: payload caches stay bounded and clear" tags=[:server, :slow] setup=[ServerSetup] begin
    root = mktempdir()
    s = new_project(root; name="CacheProject", imports=String[])
    first_id = UUID("71000000-0000-4000-8000-000000000001")
    second_id = UUID("71000000-0000-4000-8000-000000000002")
    third_id = UUID("71000000-0000-4000-8000-000000000003")
    add_cell!(s, "sheet1.jl", "cache_a = 1"; id=first_id)
    add_cell!(s, "sheet1.jl", "cache_b = 2"; id=second_id)
    add_cell!(s, "sheet1.jl", "cache_c = 3"; id=third_id)

    cache = Sourcebooks.PayloadCache(max_entries=2)
    payload = Sourcebooks.session_state_payload(uuid4(), s; cache=cache)
    @test payload["cells"][string(first_id)]["output"]["body"] == "1"
    @test length(cache.rendered) <= 2
    @test length(cache.catalog) <= 2
    @test !isempty(cache.rendered)
    @test !isempty(cache.catalog)

    empty!(cache)
    @test isempty(cache.rendered)
    @test isempty(cache.catalog)

    update_cell!(s, first_id, "cache_a = 4")
    updated = Sourcebooks.session_state_payload(uuid4(), s; cache=cache)
    @test updated["cells"][string(first_id)]["output"]["body"] == "4"
    @test only(filter(entry -> entry["name"] == "cache_a", updated["catalog"]))["preview"] == "4"
    @test length(cache.rendered) <= 2
    @test length(cache.catalog) <= 2

    delete_cell!(s, second_id)
    refreshed = Sourcebooks.session_state_payload(uuid4(), s; cache=cache)
    @test !haskey(refreshed["cells"], string(second_id))
    @test !haskey(cache.rendered, second_id)
    @test all(entry -> entry["name"] != "cache_b", refreshed["catalog"])
    @test !haskey(cache.catalog, :cache_b)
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

@testitem "server: import status reports installed, missing, stdlib, and unknown" tags=[:server, :slow] setup=[ServerSetup] begin
    root = copy_server_example()
    available = Sourcebooks.registry_package_names()
    missing_index = findfirst(name -> !haskey(Sourcebooks.project_dependency_versions(root), name),
        available)
    if missing_index === nothing
        @test_skip "No registry package is available for the missing case."
    else
        missing_name = available[missing_index]
        entries = Sourcebooks.import_status(root,
            ["using TOML", "using Dates", "using $missing_name", "using NotARealPackageXyz"])
        by_name = Dict(entry["name"] => entry for entry in entries)
        @test by_name["TOML"]["status"] == "installed"
        @test by_name["TOML"]["version"] != ""
        @test by_name["Dates"]["status"] == "stdlib"
        @test by_name[missing_name]["status"] == "missing"
        @test occursin(r"^\d+\.\d+\.\d+", by_name[missing_name]["version"])
        @test startswith(by_name[missing_name]["repo"], "http")
        @test by_name["NotARealPackageXyz"]["status"] == "unknown"
        @test by_name["NotARealPackageXyz"]["version"] == ""
        @test by_name["NotARealPackageXyz"]["repo"] == ""
    end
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

@testitem "server: apply imports without missing packages updates the session" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = Sourcebooks.open_session!(state, root)
        lines = ["using TOML # config files", "using Dates; import Base: show"]
        result = Sourcebooks.apply_imports(state, id, running, lines)
        @test result.frame !== nothing
        @test result.frame.session["imports"] == lines
        @test result.frame.session["import_error"] === nothing
        @test all(cell -> cell["status"] == "ok", values(result.frame.session["cells"]))
        @test running.pkg_process === nothing
        @test running.pending_imports === nothing
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: apply imports refuses unknown names" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = Sourcebooks.open_session!(state, root)
        @test_throws ArgumentError Sourcebooks.apply_imports(state, id, running,
            ["using NotARealPackageXyz"])
        @test running.pkg_process === nothing
        @test running.pending_imports === nothing
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: import sync streams output and applies imports" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        open_resp = server_post("http://127.0.0.1:$(state.port)/api/open", SERVER_TOKEN,
            Dict("path" => root))
        session_id = String(response_msgpack(open_resp)["session"]["id"])
        running = Sourcebooks.get_running_session(state, UUID(session_id))
        available = Sourcebooks.registry_package_names()
        missing_index = findfirst(name -> !haskey(Sourcebooks.project_dependency_versions(root), name),
            available)
        if missing_index === nothing
            @test_skip "No registry package is available for the sync case."
        else
            name = available[missing_index]
            lines = ["using TOML", "using $name"]
            gate = joinpath(root, "apply-gate")
            script = "println(\"adding $name\"); while !isfile($(repr(gate))); sleep(0.05); end"
            cmd = `$(Base.julia_cmd()) --startup-file=no -e $script`
            ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
                ws_receive_until(ws, msg -> msg["type"] == "session")
                job = Sourcebooks.apply_imports(state, UUID(session_id), running, lines; command=cmd)
                @test job.frame === nothing
                @test_throws ArgumentError Sourcebooks.apply_imports(state, UUID(session_id), running,
                    ["using TOML", "using Dates"])
                write(gate, "")
                seen_output = false
                applied = nothing
                done = nothing
                for _ in 1:100
                    message = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
                    if message["type"] == "pkg_output"
                        seen_output |= occursin(name, message["line"])
                    elseif message["type"] == "session"
                        applied = message["session"]
                    elseif message["type"] == "pkg_done"
                        done = message
                        break
                    end
                end
                @test seen_output
                @test done !== nothing
                @test done["job"] == job.job
                @test done["status"] == "ok"
                @test applied !== nothing
                @test applied["imports"] == lines
                @test applied["import_error"] !== nothing
            end

            # A failed sync keeps the imports that the project already saved.
            before = response_msgpack(
                server_get("http://127.0.0.1:$(state.port)/api/sessions/$session_id"))["imports"]
            other = first(filter(candidate -> candidate != name &&
                    !haskey(Sourcebooks.project_dependency_versions(root), candidate), available))
            failed_lines = ["using TOML", "using $other"]
            project_path = joinpath(root, "Project.toml")
            manifest_path = joinpath(root, "Manifest-v$(VERSION.major).$(VERSION.minor).toml")
            cp(joinpath(root, "Manifest.toml"), manifest_path)
            original_project = read(project_path, String)
            original_manifest = read(manifest_path, String)
            fail_script = "write($(repr(project_path)), \"[deps]\\n\"); " *
                "write($(repr(manifest_path)), \"\"); exit(1)"
            fail_cmd = `$(Base.julia_cmd()) --startup-file=no -e $fail_script`
            HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
                ws_receive_until(ws, msg -> msg["type"] == "session")
                @test Sourcebooks.apply_imports(state, UUID(session_id), running, failed_lines;
                    command=fail_cmd).frame === nothing
                done = ws_receive_until(ws, msg -> msg["type"] == "pkg_done")
                @test done["status"] == "error"
            end
            after = response_msgpack(
                server_get("http://127.0.0.1:$(state.port)/api/sessions/$session_id"))
            @test after["imports"] == before
            @test read(project_path, String) == original_project
            @test read(manifest_path, String) == original_manifest
            @test running.pending_imports === nothing
        end
    finally
        Sourcebooks.stop_server!(state)
    end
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

@testitem "server: registry version lookup with a fixture registry" tags=[:server, :slow] setup=[ServerSetup] begin
    function write_fixture_registry(depot, registry_name, packages)
        root = joinpath(depot, "registries", registry_name)
        mkpath(root)
        lines = String[
            "name = \"$registry_name\"",
            "uuid = \"$(uuid4())\"",
            "repo = \"https://example.invalid/$registry_name\"",
            "description = \"Fixture registry\"",
            "",
            "[packages]",
        ]
        paths = Dict{String,Int}()
        for (name, uuid, entries) in packages
            count = get(paths, name, 0) + 1
            paths[name] = count
            folder = count == 1 ? name : "$(name)$(count)"
            path = string(first(name), "/", folder)
            push!(lines, "\"$uuid\" = { name = \"$name\", path = \"$path\" }")
            package_root = joinpath(root, path)
            mkpath(package_root)
            write(joinpath(package_root, "Package.toml"),
                "name = \"$name\"\nuuid = \"$uuid\"\nrepo = \"https://example.invalid/$name\"\n")
            version_lines = String[]
            for (version, yanked) in entries
                push!(version_lines, "[\"$version\"]")
                sha = replace(string(uuid), "-" => "") * "00000000"
                push!(version_lines, "git-tree-sha1 = \"$sha\"")
                yanked && push!(version_lines, "yanked = true")
            end
            write(joinpath(package_root, "Versions.toml"), join(version_lines, "\n") * "\n")
        end
        write(joinpath(root, "Registry.toml"), join(lines, "\n") * "\n")
        return root
    end

    depot = mktempdir()
    uuid1 = string(uuid4())
    uuid2 = string(uuid4())
    write_fixture_registry(depot, "FixtureA",
        [("Widget", uuid1, [("1.2.0", false), ("1.0.0", false), ("1.1.0", true)]),
         ("Widget", uuid2, [("2.0.0", false)])])
    write_fixture_registry(depot, "FixtureB",
        [("Widget", uuid1, [("1.2.0", false), ("1.3.0", true)])])

    entries = Sourcebooks.registry_package_versions("Widget"; depots=[depot])
    @test length(entries) == 3
    @test count(entry -> entry["uuid"] == uuid1, entries) == 2
    @test any(entry -> entry["uuid"] == uuid2, entries)
    by_key = Dict((entry["registry"], entry["uuid"]) => entry for entry in entries)
    @test by_key[("FixtureA", uuid1)]["versions"] == ["1.2.0", "1.0.0"]
    @test by_key[("FixtureA", uuid1)]["latest"] == "1.2.0"
    @test by_key[("FixtureA", uuid2)]["latest"] == "2.0.0"
    @test by_key[("FixtureB", uuid1)]["versions"] == ["1.2.0"]

    @test isempty(Sourcebooks.registry_package_versions("NoSuchWidget"; depots=[depot]))

    root = mktempdir()
    write(joinpath(root, "Project.toml"), "name = \"FixtureBook\"\n\n[deps]\nWidget = \"$uuid1\"\n\n[compat]\nWidget = \"=1.0.0\"\n")
    widget = Sourcebooks.package_versions_payload(root, "Widget"; depots=[depot])
    @test widget["stdlib"] === false
    @test widget["registry_installed"] === true
    @test widget["compat"] == "=1.0.0"
    @test widget["custom_compat"] === false
    @test length(widget["entries"]) == 3

    stdlib = Sourcebooks.package_versions_payload(root, "Dates"; depots=[depot])
    @test stdlib["stdlib"] === true
    @test isempty(stdlib["entries"])

    empty_depot = mktempdir()
    @test isempty(Sourcebooks.available_registries(depots=[empty_depot]))
    missing = Sourcebooks.package_versions_payload(root, "Widget"; depots=[empty_depot])
    @test missing["registry_installed"] === false
    @test isempty(missing["entries"])
end

@testitem "server: failed environment jobs restore project and manifest bytes" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = Sourcebooks.open_session!(state, root)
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

@testitem "server: version change restarts worker and keeps saved cell edits" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    try
        root = copy_server_example()
        id, running = Sourcebooks.open_session!(state, root)
        old_pid = Sourcebooks.call_worker_ping(running.worker)
        cell_id = "10000000-0000-4000-8000-000000000003"
        server_apply!(state, id, "update_cell", Dict(
            "cell_id" => cell_id,
            "code" => "weight = 42",
        ))
        @test occursin("weight = 42", read(joinpath(root, "src", "inputs.jl"), String))
        ok_cmd = `$(Base.julia_cmd()) --startup-file=no -e 'exit(0)'`
        Sourcebooks.apply_package_compat(state, id, running, "TOML", "version";
            value="1.0.3", command=ok_cmd)
        @test timedwait(() -> Sourcebooks.package_state_payload(running)["status"] == "ok", 45) == :ok
        @test Sourcebooks.project_compat(root, "TOML") == "=1.0.3"
        @test Sourcebooks.call_worker_ping(running.worker) != old_pid
        @test running.payload["cells"][cell_id]["code"] == "weight = 42"
        @test running.payload["cells"][cell_id]["status"] == "ok"
    finally
        Sourcebooks.stop_server!(state)
    end
end

@testitem "server: stale Project.toml editor buffer is refused" tags=[:server, :slow] setup=[ServerSetup] begin
    state, _ = start_test_server()
    ws_headers = ["Cookie" => "sourcebooks_token=$SERVER_TOKEN"]
    try
        root = copy_server_example()
        open_resp = server_post("http://127.0.0.1:$(state.port)/api/open", SERVER_TOKEN,
            Dict("path" => root))
        session_id = String(response_msgpack(open_resp)["session"]["id"])
        project_path = joinpath(root, "Project.toml")
        ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$session_id"
        HTTP.WebSockets.open(ws_url; headers=ws_headers) do ws
            ws_receive_until(ws, msg -> msg["type"] == "session")
            opened = ws_send_action(ws, "read_project_toml")
            @test opened["type"] == "project_toml"
            @test opened["writable"] === true
            @test opened["revision"] isa String

            # An external edit makes the loaded revision stale.
            updated_disk = opened["text"] * "\n# changed on disk\n"
            write(project_path, updated_disk)
            stale = ws_send_action(ws, "write_project_toml", Dict(
                "text" => replace(opened["text"], "julia = \"1.13\"" => "julia = \"1.13\""),
                "revision" => opened["revision"],
            ))
            @test stale["type"] == "error"
            @test stale["code"] == "invalid_argument"
            @test read(project_path, String) == updated_disk

            reloaded = ws_send_action(ws, "read_project_toml")
            invalid = ws_send_action(ws, "write_project_toml", Dict(
                "text" => reloaded["text"] * "\n[compat]\nTOML = \"bad range\"\n",
                "revision" => reloaded["revision"],
            ))
            @test invalid["type"] == "error"
            @test read(project_path, String) == updated_disk
        end
    finally
        Sourcebooks.stop_server!(state)
    end
end
