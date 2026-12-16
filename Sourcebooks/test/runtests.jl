using TestItemRunner

# Test items carry one area tag (`:format`, `:server`, ...) and one speed tag
# (`:fast` or `:slow`). `SOURCEBOOKS_TEST_TAGS` is a comma-separated list of tags;
# a test item runs when it has any one of them. An empty value runs every item.
const TEST_TAGS = String[
    strip(tag) for tag in split(get(ENV, "SOURCEBOOKS_TEST_TAGS", ""), ",") if
    !isempty(strip(tag))
]

const TEST_FILES = [
    "catalog.jl",
    "completions.jl",
    "docs.jl",
    "format.jl",
    "fresh_process.jl",
    "logs.jl",
    "package_parity.jl",
    "reactivity.jl",
    "restart.jl",
    "session_open.jl",
    "server.jl",
    "statistics.jl",
    "topology.jl",
    "visual_editor_interface.jl",
    "visual_editors.jl",
]

# Including each file catches syntax errors before the runner starts. The
# `@testitem` macro does nothing at include time.
for file in TEST_FILES
    include(file)
end

tag_matches(item) = isempty(TEST_TAGS) || any(tag -> String(tag) in TEST_TAGS, item.tags)

@run_package_tests filter=tag_matches
