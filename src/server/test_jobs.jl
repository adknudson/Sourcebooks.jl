const TEST_PREFIX = "SOURCEBOOKS_TEST\t"
const TEST_LINE_LIMIT = 4000

"""
    test_item_name(code)

The title of a cell whose code is one `@testitem` expression, or `nothing` for
any other cell.
"""
function test_item_name(code::AbstractString)
    expr = Meta.parseall(code)
    expr isa Expr && expr.head === :toplevel || return nothing
    args = [arg for arg in expr.args if !(arg isa LineNumberNode)]
    length(args) == 1 || return nothing
    call = only(args)
    call isa Expr && call.head === :macrocall || return nothing
    call.args[1] === Symbol("@testitem") || return nothing
    length(call.args) >= 3 || return nothing
    title = call.args[3]
    return title isa String ? title : nothing
end

"""
    test_items(running)

Every runnable test cell in the session payload, sorted by sheet and name.
"""
function test_items(running::RunningSession)
    return lock(running.lock) do
        cells = get(running.payload, "cells", Dict{String,Any}())
        items = Dict{String,Any}[]
        for (id, cell) in cells
            code = get(cell, "code", "")
            name = test_item_name(code)
            name === nothing && continue
            push!(items, Dict{String,Any}(
                "cell_id" => string(id),
                "name" => name,
                "sheet" => get(cell, "sheet", ""),
                "code" => code,
            ))
        end
        sort!(items; by=item -> (string(item["sheet"]), string(item["name"])))
        return items
    end
end

"""
    test_source_ranges(root, items)

Map each test cell to its saved file and line range. The range starts on the
line after the cell UUID marker and ends before the next marker.
"""
function test_source_ranges(root::AbstractString, items)
    ranges = Dict{String,Any}[]
    for item in items
        path = normpath(joinpath(root, "src", string(item["sheet"])))
        isfile(path) || continue
        lines = readlines(path)
        marker = "# ╔═╡ " * string(item["cell_id"])
        start = findfirst(line -> strip(line) == marker, lines)
        start === nothing && continue
        stop = findnext(line -> startswith(strip(line), "# ╔═╡"), lines, start + 1)
        stop = stop === nothing ? length(lines) : stop - 1
        while stop > start && isempty(strip(lines[stop]))
            stop -= 1
        end
        push!(ranges, Dict{String,Any}(
            "cell_id" => string(item["cell_id"]),
            "file" => path,
            "start" => start + 1,
            "stop" => stop,
        ))
    end
    return ranges
end

function test_source_hashes(items)
    return Dict{String,UInt}(string(item["cell_id"]) => hash(string(item["code"]))
        for item in items)
end

function test_cell_for_line(ranges, file, line)
    file === nothing && return nothing
    line isa Integer || return nothing
    path = normpath(abspath(String(file)))
    for range in ranges
        range["file"] == path || continue
        range["start"] <= line <= range["stop"] && return string(range["cell_id"])
    end
    return nothing
end

"""
    test_run_command(root, sheet, name)

Build the child command for one test run. The runner script creates its own
test environment, so the command needs no `--project` flag.
"""
function test_run_command(root::AbstractString, sheet::AbstractString="", name::AbstractString="")
    runner = joinpath(@__DIR__, "test_runner.jl")
    cmd = `$(Base.julia_cmd()) $(String(runner)) $(String(root)) $(String(sheet)) $(String(name))`
    # Pkg.test narrows JULIA_LOAD_PATH for the test process. The child needs the
    # default path to find Pkg, TOML, and SHA before it activates its own env.
    return addenv(cmd, "JULIA_LOAD_PATH" => nothing)
end

function broadcast_test!(state::ServerState, session_id::UUID, message)
    return broadcast_package!(state, session_id, message)
end

function record_test_line!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, text::AbstractString,
)
    line = length(text) > TEST_LINE_LIMIT ? first(text, TEST_LINE_LIMIT) * "…" : String(text)
    kept = lock(running.lock) do
        running.test_job == job || return false
        push!(running.test_lines, line)
        length(running.test_lines) > TEST_LINE_LIMIT && popfirst!(running.test_lines)
        return true
    end
    kept && broadcast_test!(state, session_id, Dict(
        "type" => "test_output",
        "job" => job,
        "line" => line,
    ))
    return nothing
end

"""
    handle_test_line!(state, session_id, running, job, line)

Parse one line from the child runner. JSON events carry the per-test results.
Other output is kept as run text.
"""
function handle_test_line!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, line::AbstractString,
)
    if !startswith(line, TEST_PREFIX)
        isempty(strip(line)) || record_test_line!(state, session_id, running, job, line)
        return nothing
    end
    event = try
        JSON.parse(line[length(TEST_PREFIX)+1:end])
    catch
        return nothing
    end
    event isa AbstractDict || return nothing
    kind = get(event, "kind", "")

    if kind == "test"
        payload = lock(running.lock) do
            running.test_job == job || return nothing
            cell_id = test_cell_for_line(running.test_ranges, get(event, "file", nothing),
                get(event, "line", nothing))
            cell_id === nothing && return nothing
            cell = get(get(running.payload, "cells", Dict{String,Any}()), cell_id, nothing)
            stale = cell === nothing ||
                hash(string(get(cell, "code", ""))) != get(running.test_hashes, cell_id, UInt(0))
            status = stale ? "stale" : string(get(event, "status", "error"))
            previous = get(running.test_results, UUID(cell_id), nothing)
            previous_failed = previous !== nothing &&
                previous["status"] in ("fail", "error", "stale")
            result = Dict{String,Any}(
                "status" => status,
                "name" => string(get(event, "name", "")),
                "expression" => string(get(event, "expression", "")),
                "message" => string(get(event, "message", "")),
                "file" => get(event, "file", nothing),
                "line" => get(event, "line", nothing),
            )
            # One cell can run several @test expressions. Keep the first failure
            # so a later pass cannot hide it.
            if !(previous_failed && status == "pass")
                running.test_results[UUID(cell_id)] = result
            end
            return Dict{String,Any}("type" => "test_event", "job" => job, "cell_id" => cell_id,
                "result" => running.test_results[UUID(cell_id)])
        end
        payload === nothing || broadcast_test!(state, session_id, payload)
    elseif kind == "error"
        record_test_line!(state, session_id, running, job,
            "Test run failed: " * string(get(event, "message", "unknown error")))
    end
    return nothing
end

function read_test_output!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, io::IO,
)
    buffer = IOBuffer()
    while !eof(io)
        chunk = try
            readavailable(io)
        catch err
            err isa InterruptException && rethrow()
            break
        end
        isempty(chunk) && (yield(); continue)
        for byte in chunk
            if byte == 0x0a || byte == 0x0d
                handle_test_line!(state, session_id, running, job, String(take!(buffer)))
            else
                write(buffer, byte)
            end
        end
    end
    leftover = String(take!(buffer))
    isempty(leftover) || handle_test_line!(state, session_id, running, job, leftover)
    return nothing
end

function finish_test_job!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, process::Base.Process, io::IO,
)
    read_test_output!(state, session_id, running, job, io)
    status = try
        wait(process)
        lock(running.lock) do
            running.test_job == job || return :stale
            running.test_status === :interrupted && return :interrupted
            return success(process) ? :ok : :error
        end
    catch err
        err isa InterruptException && rethrow()
        :error
    end
    status === :stale && return nothing
    label = lock(running.lock) do
        running.test_job == job || return nothing
        running.test_process = nothing
        running.test_status = status
        return running.test_label
    end
    label === nothing && return nothing
    broadcast_test!(state, session_id, Dict(
        "type" => "test_done",
        "job" => job,
        "label" => label,
        "status" => string(status),
    ))
    return nothing
end

"""
    start_test_run!(state, session_id, running; sheet="", name="")

Run every test item, or one item named by `name` on `sheet`. Only one run at a
time. The source ranges and code hashes are captured before the child starts, so
results from a changed cell are marked stale instead of shown as current.
"""
function start_test_run!(state::ServerState, session_id::UUID, running::RunningSession;
    sheet::AbstractString="", name::AbstractString="",
)
    items = test_items(running)
    isempty(items) && throw(ArgumentError("This workbook has no test items."))
    if !isempty(name)
        any(item -> item["name"] == name && (isempty(sheet) || item["sheet"] == sheet), items) ||
            throw(ArgumentError("Test item $(repr(name)) was not found."))
    end
    ranges = test_source_ranges(running.root, items)
    hashes = test_source_hashes(items)
    cmd = test_run_command(running.root, sheet, name)
    job, process, pipe = lock(running.lock) do
        running.closed && throw(ArgumentError("The project is closed."))
        running.test_process === nothing ||
            throw(ArgumentError("A test run is already running."))
        running.test_job += 1
        running.test_lines = String[]
        running.test_status = :running
        running.test_label = isempty(name) ? "all test items" : String(name)
        running.test_results = Dict{UUID,Dict{String,Any}}()
        running.test_ranges = ranges
        running.test_hashes = hashes
        pipe = Pipe()
        process = Base.run(pipeline(cmd; stdout=pipe, stderr=pipe); wait=false)
        close(pipe.in)
        running.test_process = process
        return running.test_job, process, pipe
    end
    @async finish_test_job!(state, session_id, running, job, process, pipe.out)
    return job
end

function stop_test_run!(running::RunningSession)
    process = lock(running.lock) do
        process = running.test_process
        (process === nothing || !Base.process_running(process)) && return nothing
        running.test_status = :interrupted
        return process
    end
    process === nothing && return false
    try
        Base.process_running(process) && kill(process)
    catch err
        err isa Base.ProcessFailedException || rethrow()
    end
    return true
end

function test_state_payload(running::RunningSession)
    return lock(running.lock) do
        Dict{String,Any}(
            "type" => "test_state",
            "job" => running.test_job,
            "label" => running.test_label,
            "status" => string(running.test_status),
            "lines" => copy(running.test_lines),
            "results" => Dict{String,Any}(string(id) => copy(result)
                for (id, result) in running.test_results),
        )
    end
end

function test_items_payload(running::RunningSession)
    state = test_state_payload(running)
    return Dict{String,Any}(
        "type" => "tests",
        "job" => state["job"],
        "items" => test_items(running),
        "status" => state["status"],
        "label" => state["label"],
        "results" => state["results"],
        "lines" => state["lines"],
    )
end
