using Test
using Sourcebooks

# `ALL` runs every suite in one process. `FAST` skips the suites that start a
# server or a worker process. `SLOW` runs only those suites, in a process of
# its own.
const TEST_GROUPS = ("ALL", "FAST", "SLOW")

const FAST_SUITES = [
    "format.jl",
    "topology.jl",
    "session_open.jl",
    "logs.jl",
    "reactivity.jl",
    "restart.jl",
    "package_parity.jl",
    "fresh_process.jl",
    "catalog.jl",
    "completions.jl",
    "docs.jl",
    "statistics.jl",
]

const SLOW_SUITES = ["server.jl"]

"""
    selected_group(raw)

Return the test group named by `raw`, or raise for an unknown name.
"""
function selected_group(raw::AbstractString)
    group = uppercase(strip(raw))
    group in TEST_GROUPS || error(
        "SOURCEBOOKS_TEST_GROUP must be one of $(join(TEST_GROUPS, ", ")); got $(repr(raw)).",
    )
    return group
end

"""
    selected_suites(group)

Return the suite files that `group` runs.
"""
function selected_suites(group::AbstractString)
    group == "FAST" && return FAST_SUITES
    group == "SLOW" && return SLOW_SUITES
    return vcat(FAST_SUITES, SLOW_SUITES)
end

const TEST_GROUP = selected_group(get(ENV, "SOURCEBOOKS_TEST_GROUP", "ALL"))

println("Sourcebooks test group: ", TEST_GROUP)
for suite in selected_suites(TEST_GROUP)
    include(suite)
end
