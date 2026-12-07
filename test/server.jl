using Test
using Dates
using HTTP
using UUIDs
using Sourcebooks
import JSON3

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
response_json(response) = JSON3.read(response_text(response))

function server_get(url, token=SERVER_TOKEN; headers=auth_headers(token))
    return HTTP.get(url; headers=headers, status_exception=false)
end

function server_post(url, token, payload=Dict{String,Any}())
    return HTTP.request("POST", url;
        headers=auth_headers(token),
        body=JSON3.write(payload),
        status_exception=false,
    )
end

function start_test_server()
    config = joinpath(mktempdir(), "config.toml")
    state = Sourcebooks.start_server(;
        host="127.0.0.1",
        port=0,
        token=SERVER_TOKEN,
        config_path=config,
        frontend_dir=SERVER_FRONTEND_ROOT,
    )
    return state, config
end

@testset "recent projects store" begin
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
end

@testset "local server" begin
    state, config = start_test_server()
    base = "http://127.0.0.1:$(state.port)"
    try
        @testset "token auth" begin
            response = HTTP.get(base * "/"; status_exception=false)
            @test response.status == 403
            @test occursin("session token", response_text(response))

            response = server_get(base * "/api/home", "wrong-token")
            @test response.status == 403

            response = server_get("$base/?token=$SERVER_TOKEN"; headers=Pair{String,String}[])
            @test response.status == 200
            @test occursin("text/html", HTTP.header(response, "Content-Type"))
            @test occursin("Sourcebooks", response_text(response))
            @test occursin("sourcebooks_token=$SERVER_TOKEN", HTTP.header(response, "Set-Cookie"))

            response = server_get(base * "/api/home"; headers=cookie_headers())
            @test response.status == 200
            @test response_json(response).version == string(Sourcebooks.SOURCEBOOKS_VERSION)
        end

        @testset "static assets" begin
            response = server_get(base * "/assets/launcher.js")
            @test response.status == 200
            @test occursin("text/javascript", HTTP.header(response, "Content-Type"))
            @test occursin("requestJSON", response_text(response))

            response = server_get(base * "/assets/style.css")
            @test response.status == 200
            @test occursin("text/css", HTTP.header(response, "Content-Type"))

            response = server_get(base * "/assets/missing.js")
            @test response.status == 404
        end

        @testset "api validation" begin
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict{String,Any}())
            @test response.status == 400
            @test haskey(response_json(response), :error)

            response = server_post(base * "/api/sessions/not-a-uuid/close", SERVER_TOKEN)
            @test response.status == 400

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
            matches = response_json(response).matches
            @test any(match -> endswith(match, "Alpha/"), matches)
            @test any(match -> endswith(match, "Alpine/"), matches)
            @test !any(match -> endswith(match, "Beta/"), matches)
        end

        @testset "open and close a project" begin
            root = copy_server_example()
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
            @test response.status == 200
            session = response_json(response).session
            @test session.name == "ReactiveProject"
            @test session.status == "ready"
            @test session.sheets == 3
            id = String(session.id)

            recent = Sourcebooks.read_recent(config)
            @test recent[1].name == "ReactiveProject"
            @test recent[1].root == abspath(root)

            # A second open request reuses the live session.
            response = server_post(base * "/api/open", SERVER_TOKEN, Dict("path" => root))
            @test String(response_json(response).session.id) == id

            response = server_post(base * "/api/sessions/$id/close", SERVER_TOKEN)
            @test response.status == 200
            @test isempty(response_json(server_get(base * "/api/home")).sessions)

            response = server_post(base * "/api/sessions/$id/close", SERVER_TOKEN)
            @test response.status == 404
        end

        @testset "create a project with sheet kinds" begin
            root = joinpath(mktempdir(), "NewBook")
            payload = Dict(
                "name" => "NewBook",
                "root" => root,
                "sheets" => [
                    Dict("name" => "summary", "kind" => "summary"),
                    Dict("name" => "inputs", "kind" => "calculation"),
                    Dict("name" => "calculations", "kind" => "calculation"),
                ],
            )
            response = server_post(base * "/api/new", SERVER_TOKEN, payload)
            @test response.status == 201
            session = response_json(response).session
            @test session.name == "NewBook"
            @test session.sheets == 3

            source = joinpath(root, "src")
            @test isfile(joinpath(source, "NewBook.jl"))
            @test Sourcebooks.read_sheet_file(joinpath(source, "summary.jl")).kind === :summary
            @test Sourcebooks.read_sheet_file(joinpath(source, "inputs.jl")).kind === :calculation

            id = String(session.id)
            @test server_post(base * "/api/sessions/$id/close", SERVER_TOKEN).status == 200
        end

        @testset "websocket messages" begin
            url = "ws://127.0.0.1:$(state.port)/ws?token=$SERVER_TOKEN"
            HTTP.WebSockets.open(url) do ws
                hello = JSON3.read(String(HTTP.WebSockets.receive(ws)))
                @test hello.type == "hello"
                @test hello.version == string(Sourcebooks.SOURCEBOOKS_VERSION)

                HTTP.WebSockets.send(ws, JSON3.write(Dict("type" => "ping")))
                pong = JSON3.read(String(HTTP.WebSockets.receive(ws)))
                @test pong.type == "pong"

                HTTP.WebSockets.send(ws, JSON3.write(Dict("type" => "refresh")))
                refreshed = JSON3.read(String(HTTP.WebSockets.receive(ws)))
                @test refreshed.type == "home"
                @test haskey(refreshed.home, :sessions)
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
