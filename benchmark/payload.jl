using Sourcebooks
using UUIDs

const PAYLOAD_SAMPLES = 30
const PAYLOAD_WARMUPS = 5
const PAYLOAD_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")
const PAYLOAD_WEIGHT_ID = UUID("10000000-0000-4000-8000-000000000003")

function percentile(sorted_values::AbstractVector, fraction::Float64)
    isempty(sorted_values) && return NaN
    rank = clamp(ceil(Int, fraction * length(sorted_values)), 1, length(sorted_values))
    return sorted_values[rank]
end

format_time(seconds::Real) = seconds < 0.001 ?
    string(round(seconds * 1e6; digits=1), " us") :
    string(round(seconds * 1e3; digits=1), " ms")

format_bytes(bytes::Integer) = bytes < 1024^2 ?
    string(round(bytes / 1024; digits=1), " KiB") :
    string(round(bytes / 1024^2; digits=1), " MiB")

"""
    payload_once(session, id, cache)

Build one full session payload and encode it with MsgPack.
"""
function payload_once(session, id, cache)
    payload = Sourcebooks.session_state_payload(id, session; cache=cache)
    encoded = Sourcebooks.pack_msgpack(Dict("type" => "session", "session" => payload))
    return length(encoded)
end

"""
    sample_payload(label, session, id, cache)

Measure the payload build and encode path after warmup.
"""
function sample_payload(label::AbstractString, session, id, cache)
    for _ in 1:PAYLOAD_WARMUPS
        payload_once(session, id, cache)
    end
    times = Float64[]
    allocations = Int[]
    encoded = 0
    for _ in 1:PAYLOAD_SAMPLES
        GC.gc(false)
        result = @timed payload_once(session, id, cache)
        encoded = result.value
        push!(times, result.time)
        push!(allocations, result.bytes)
    end
    sort!(times)
    sort!(allocations)
    return (
        label=label,
        count=PAYLOAD_SAMPLES,
        p50=percentile(times, 0.5),
        p95=percentile(times, 0.95),
        bytes=percentile(allocations, 0.5),
        encoded=encoded,
    )
end

function print_header()
    println("Sourcebooks payload benchmark")
    println("Julia: ", VERSION)
    println("Machine: ", Sys.MACHINE, " / ", Sys.ARCH, " / ", Sys.KERNEL)
    println("CPU: ", Sys.CPU_NAME, " (", Sys.CPU_THREADS, " threads)")
    println("Threads: ", Threads.nthreads())
    println("Project: examples/reactive_project")
    println()
    println(rpad("action", 26), lpad("n", 4), "  ", rpad("p50", 10),
        rpad("p95", 10), rpad("allocs", 12), lpad("encoded", 9))
end

function print_row(row)
    println(rpad(row.label, 26), lpad(string(row.count), 4), "  ",
        rpad(format_time(row.p50), 10),
        rpad(format_time(row.p95), 10),
        rpad(format_bytes(row.bytes), 12),
        lpad(string(row.encoded), 9))
end

function main()
    session = open_project(PAYLOAD_EXAMPLE_ROOT)
    id = uuid4()
    print_header()

    print_row(sample_payload("uncached snapshot", session, id, nothing))
    cache = Sourcebooks.PayloadCache()
    print_row(sample_payload("cached snapshot", session, id, cache))

    update_cell!(session, PAYLOAD_WEIGHT_ID, "weight = 2")
    print_row(sample_payload("cached after edit", session, id, cache))
    print_row(sample_payload("uncached after edit", session, id, nothing))

    println()
    println("Each sample builds one session payload and encodes it with MsgPack.")
    println("The cached rows reuse one per-session cache across warmup and samples.")
end

main()
