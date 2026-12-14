# Child process runner for the Tests pane. The server starts this script with a
# workbook root, an optional sheet, and an optional test item name.
#
# Test items live in the workbook cells under src/. The runner builds a temporary
# environment with the workbook and the test target dependencies, then asks
# TestItemRunner to run the matching items. Events go to stdout as JSON lines.

using Pkg
using TOML
using SHA

const ROOT = ARGS[1]
const SHEET = length(ARGS) >= 2 ? ARGS[2] : ""
const NAME = length(ARGS) >= 3 ? ARGS[3] : ""
const PREFIX = "SOURCEBOOKS_TEST\t"
const RUNNER_VERSION = "1"

function emit(payload)
    print(stdout, PREFIX, JSON.json(payload), "\n")
    flush(stdout)
    return nothing
end

function test_dependencies(root)
    names = String["TestItemRunner", "JSON"]
    project_path = joinpath(root, "Project.toml")
    isfile(project_path) || return names
    project = try
        TOML.parsefile(project_path)
    catch
        return names
    end
    targets = get(project, "targets", nothing)
    targets isa AbstractDict || return names
    for name in get(targets, "test", String[])
        name = String(name)
        name == "Test" && continue
        name in names || push!(names, name)
    end
    return names
end

function project_key(root)
    parts = String[RUNNER_VERSION, abspath(root)]
    for name in ("Project.toml", "Manifest.toml")
        path = joinpath(root, name)
        push!(parts, isfile(path) ? bytes2hex(sha1(read(path))) : "")
    end
    return bytes2hex(sha1(join(parts, "\n")))
end

function test_environment(root)
    key = project_key(root)
    cache = joinpath(first(DEPOT_PATH), "sourcebooks", "test-env", key)
    stamp = joinpath(cache, "stamp")
    if !isfile(stamp) || read(stamp, String) != key
        temp = mktempdir()
        env = joinpath(temp, "env")
        Pkg.activate(env; io=devnull)
        Pkg.develop(path=root; io=devnull)
        Pkg.add(test_dependencies(root); io=devnull)
        rm(cache; force=true, recursive=true)
        mkpath(dirname(cache))
        cp(env, cache)
        write(stamp, key)
        rm(temp; force=true, recursive=true)
    end
    return cache
end

env = test_environment(ROOT)
Pkg.activate(env; io=devnull)

using TestItemRunner
using Test
import JSON

mutable struct EventTestSet <: Test.AbstractTestSet
    description::String
    results::Vector{Any}
end

EventTestSet(description; verbose=false, failfast=false) = EventTestSet(String(description), Any[])

function source_location(result)
    source = hasfield(typeof(result), :source) ? getfield(result, :source) : nothing
    source isa LineNumberNode || return nothing, nothing
    file = source.file === nothing ? nothing : String(source.file)
    return file, source.line
end

function result_status(result)
    result isa Test.Pass && return "pass"
    result isa Test.Fail && return "fail"
    result isa Test.Error && return "error"
    result isa Test.Broken && return "broken"
    return nothing
end

function result_expression(result)
    if result isa Test.Error
        return sprint(showerror, result.value)
    elseif hasfield(typeof(result), :data)
        return string(getfield(result, :data))
    end
    return ""
end

function result_message(result)
    result isa Test.Fail && return string(result.value)
    result isa Test.Error && return sprint(showerror, result.value)
    return ""
end

function Test.record(ts::EventTestSet, result)
    push!(ts.results, result)
    status = result_status(result)
    status === nothing && return nothing
    file, line = source_location(result)
    emit(Dict(
        "kind" => "test",
        "name" => ts.description,
        "status" => status,
        "expression" => result_expression(result),
        "message" => result_message(result),
        "file" => file,
        "line" => line,
    ))
    return nothing
end

function Test.finish(ts::EventTestSet)
    emit(Dict(
        "kind" => "testset_finish",
        "name" => ts.description,
        "passed" => count(result -> result isa Test.Pass, ts.results),
        "failed" => count(result -> result isa Test.Fail, ts.results),
        "errored" => count(result -> result isa Test.Error, ts.results),
        "broken" => count(result -> result isa Test.Broken, ts.results),
    ))
    return ts
end

filter = if isempty(NAME)
    nothing
else
    item -> item.name == NAME && (isempty(SHEET) || basename(item.filename) == SHEET)
end

try
    TestItemRunner.run_tests(ROOT; filter=filter, testset=EventTestSet)
catch err
    emit(Dict("kind" => "error", "message" => sprint(showerror, err)))
    exit(1)
end
