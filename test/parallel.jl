# Run the FAST and SLOW groups at the same time, each in its own process.
#
#   julia --startup-file=no --project=. test/parallel.jl
const ROOT = normpath(joinpath(@__DIR__, ".."))
const GROUPS = ("FAST", "SLOW")

"""
    start_group(group, log_dir)

Start `Pkg.test()` for one group and send its output to a log file.
"""
function start_group(group::AbstractString, log_dir::AbstractString)
    log_path = joinpath(log_dir, "sourcebooks-$(lowercase(group)).log")
    command = `$(Base.julia_cmd()) --startup-file=no --project=$ROOT -e "using Pkg; Pkg.test()"`
    command = addenv(command, "SOURCEBOOKS_TEST_GROUP" => group)
    stream = open(log_path, "w")
    process = run(pipeline(command; stdout=stream, stderr=stream); wait=false)
    return (; group, log_path, stream, process)
end

function main()
    log_dir = mktempdir(; prefix="sourcebooks-test-")
    started = time()
    jobs = map(GROUPS) do group
        job = start_group(group, log_dir)
        println("Started ", job.group, " (log: ", job.log_path, ")")
        return job
    end

    results = map(jobs) do job
        wait(job.process)
        close(job.stream)
        return success(job.process)
    end

    for (job, ok) in zip(jobs, results)
        println(rpad(job.group, 6), ok ? "passed" : "FAILED")
        ok || println("\n", read(job.log_path, String))
    end
    println("Both groups ran in ", round(time() - started; digits=1), " s.")
    return all(results)
end

main() || error("One or more test groups failed.")
