using HTTP
using Sourcebooks
using UUIDs

const STARTUP_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")
const STARTUP_TOKEN = "startup-benchmark-token"
const STARTUP_FRONTEND_ROOT = joinpath(@__DIR__, "..", "frontend")
const STARTUP_WEIGHT_ID = UUID("10000000-0000-4000-8000-000000000003")
const STARTUP_TABLE_ID = UUID("31000000-0000-4000-8000-000000000001")
const STARTUP_TABLE_CODE = "page_table = (index = collect(1:25), square = [i^2 for i in 1:25])"
const STARTUP_WARM_OPENS = 3
const STARTUP_RUNNER_SAMPLES = 3

function format_time(seconds::Real)
    seconds < 0.001 && return string(round(seconds * 1e6; digits=1), " us")
    return string(round(seconds * 1e3; digits=1), " ms")
end

function percentile(sorted_values::AbstractVector, fraction::Float64)
    isempty(sorted_values) && return NaN
    rank = clamp(ceil(Int, fraction * length(sorted_values)), 1, length(sorted_values))
    return sorted_values[rank]
end

"""
    timed(f)

Measure one call and return both its result and its wall time in seconds.
"""
function timed(f::Function)
    started = time_ns()
    result = f()
    return result, (time_ns() - started) / 1e9
end

"""
    copy_example()

Copy the example package into a temporary directory and add one 25-row table
cell. The added cell gives the output page fetch a second page to load.
"""
function copy_example()
    root = mktempdir(; prefix="sourcebooks-startup-")
    for entry in readdir(STARTUP_EXAMPLE_ROOT)
        cp(joinpath(STARTUP_EXAMPLE_ROOT, entry), joinpath(root, entry); force=true)
    end
    project = Sourcebooks.read_project_files(root)
    summary_index = findfirst(sheet -> sheet.name == "reports/summary.jl", project.sheets)
    summary_index === nothing && error("Timing fixture has no reports/summary.jl sheet.")
    summary = project.sheets[summary_index]
    cell = Cell(STARTUP_TABLE_CODE; id=STARTUP_TABLE_ID, sheet="reports/summary.jl", layer=:summary)
    push!(summary.cells, cell)
    push!(summary.display_order, STARTUP_TABLE_ID)
    Sourcebooks.write_sheet_file(joinpath(root, "src", "reports", "summary.jl"), summary)
    return root
end

function start_timing_server()
    config = joinpath(mktempdir(), "config.toml")
    return Sourcebooks.start_server(;
        options=Sourcebooks.SourcebooksOptions(host="127.0.0.1", port=0),
        token=STARTUP_TOKEN,
        config_path=config,
        frontend_dir=STARTUP_FRONTEND_ROOT,
    )
end

function receive_until(ws, predicate; limit::Int=20)
    for _ in 1:limit
        message = Sourcebooks.unpack_msgpack(HTTP.WebSockets.receive(ws))
        predicate(message) && return message
    end
    error("Did not receive a matching WebSocket message within $limit frames.")
end

function send_action(ws, kind::AbstractString, payload::AbstractDict, session_id::AbstractString)
    request_id = string(uuid4())
    message = Dict{String,Any}(
        "type" => String(kind),
        "request_id" => request_id,
        "session_id" => String(session_id),
    )
    merge!(message, payload)
    HTTP.WebSockets.send(ws, Sourcebooks.pack_msgpack(message))
    reply = receive_until(ws, message -> get(message, "request_id", nothing) == request_id)
    reply["type"] == "error" && error("Action $kind failed: $(reply["message"])")
    return reply
end

"""
    measure_first_actions(state, session_id)

Connect one editor WebSocket and measure the first edit, completion, and output
page fetch against the live worker.
"""
function measure_first_actions(state, session_id::UUID)
    timings = Dict{String,Float64}()
    ws_url = "ws://127.0.0.1:$(state.port)/ws?session_id=$(session_id)"
    headers = ["Cookie" => "sourcebooks_token=$STARTUP_TOKEN"]
    HTTP.WebSockets.open(ws_url; headers=headers) do ws
        receive_until(ws, message -> message["type"] == "hello")
        receive_until(ws, message -> message["type"] == "session")

        ack, elapsed = timed() do
            send_action(ws, "update_cell", Dict{String,Any}(
                "cell_id" => string(STARTUP_WEIGHT_ID),
                "code" => "weight = 2",
                "force_run" => true,
            ), string(session_id))
        end
        ack["type"] == "ack" || error("First edit returned $(ack["type"]).")
        total = ack["session"]["cells"]["20000000-0000-4000-8000-000000000004"]["output"]["body"]
        total == "22" || error("First edit produced total $(repr(total)).")
        timings["first edit"] = elapsed

        completion, elapsed = timed() do
            send_action(ws, "complete", Dict{String,Any}(
                "code" => "wei",
                "pos" => 3,
            ), string(session_id))
        end
        completion["type"] == "completions" || error("Completion returned $(completion["type"]).")
        labels = Set(String(item["label"]) for item in completion["items"])
        "weight" in labels || error("Completion result does not include weight.")
        timings["first completion"] = elapsed

        page, elapsed = timed() do
            send_action(ws, "get_output_page", Dict{String,Any}(
                "cell_id" => string(STARTUP_TABLE_ID),
                "page" => 1,
            ), string(session_id))
        end
        page["type"] == "output_page" || error("Output page returned $(page["type"]).")
        body = page["output"]["body"]
        body["page"] == 1 || error("Output page returned page $(body["page"]).")
        length(body["rows"]) == 10 || error("Output page returned $(length(body["rows"])) rows.")
        body["has_more"] || error("Output page reported no more rows.")
        timings["output page fetch"] = elapsed
    end
    return timings
end

function measure_runner_startup()
    samples = Float64[]
    first_elapsed = 0.0
    for index in 1:STARTUP_RUNNER_SAMPLES
        worker, elapsed = timed(() -> Sourcebooks.start_project_worker())
        Sourcebooks.stop_project_worker(worker)
        index == 1 && (first_elapsed = elapsed)
        push!(samples, elapsed)
    end
    return samples, first_elapsed
end

function print_header()
    println("Sourcebooks startup benchmark")
    println("Julia: ", VERSION)
    println("Machine: ", Sys.MACHINE, " / ", Sys.ARCH, " / ", Sys.KERNEL)
    println("CPU: ", Sys.CPU_NAME, " (", Sys.CPU_THREADS, " threads)")
    println("Memory: ", round(Sys.total_memory() / 2^30; digits=1), " GiB")
    println("Threads: ", Threads.nthreads())
    println("Fixture: examples/reactive_project with one 25-row table cell")
    println()
    println(rpad("action", 22), lpad("n", 4), "  ", rpad("p50", 10), rpad("p95", 10),
        lpad("first", 10))
end

function print_row(label::AbstractString, samples::Vector{Float64}; first=nothing)
    sorted = sort(samples)
    first_value = first === nothing ? sorted[1] : first
    println(rpad(label, 22), lpad(string(length(sorted)), 4), "  ",
        rpad(format_time(percentile(sorted, 0.5)), 10),
        rpad(format_time(percentile(sorted, 0.95)), 10),
        lpad(format_time(first_value), 10))
end

function main()
    print_header()
    state = start_timing_server()
    try
        root = copy_example()

        # The first open returns a paused server frame. The user starts the
        # worker with start_session!, then results arrive as batches finish.
        (opened, first_open) = timed(() -> Sourcebooks.open_session!(state, root))
        id, running = opened
        (_, first_hydration) = timed() do
            Sourcebooks.start_session!(state, id, running)
            Sourcebooks.wait_for_session_ready(running) === :ready ||
                error("First hydration did not reach ready.")
        end
        Sourcebooks.worker_alive(running.worker) || error("First run did not start a worker.")
        first_timings = measure_first_actions(state, id)
        Sourcebooks.close_session!(state, id)

        warm_opens = Float64[]
        warm_hydrations = Float64[]
        for _ in 1:STARTUP_WARM_OPENS
            (opened, elapsed) = timed(() -> Sourcebooks.open_session!(state, root))
            warm_id, warm_running = opened
            (_, hydration_elapsed) = timed() do
                Sourcebooks.start_session!(state, warm_id, warm_running)
                Sourcebooks.wait_for_session_ready(warm_running) === :ready ||
                    error("Warm hydration did not reach ready.")
            end
            quick = Sourcebooks.close_session!(state, warm_id)
            quick || error("Warm open did not register a session.")
            push!(warm_opens, elapsed)
            push!(warm_hydrations, hydration_elapsed)
        end

        runner_samples, first_runner = measure_runner_startup()

        print_row("first open", [first_open]; first=first_open)
        print_row("first hydration", [first_hydration]; first=first_hydration)
        print_row("warm open", warm_opens)
        print_row("warm hydration", warm_hydrations)
        print_row("runner startup", runner_samples; first=first_runner)
        print_row("first edit", [first_timings["first edit"]])
        print_row("first completion", [first_timings["first completion"]])
        print_row("output page fetch", [first_timings["output page fetch"]])
    finally
        Sourcebooks.stop_server!(state)
    end
end

main()
