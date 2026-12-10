"""
One log line captured from a cell run. `time` is the number of seconds between
the start of the run and the record.
"""
struct CellLog
    level::Symbol
    message::String
    time::Float64
end

const MAX_CELL_LOGS = 200
const MAX_CELL_LOG_CHARS = 2_000
const MAX_PENDING_LOGS = 1_000

# stdout and stderr belong to the process, not to one task. One cell must finish
# its capture before another cell redirects them.
const CELL_STDIO_LOCK = ReentrantLock()

"""
    CellLogger

Capture records for one cell run and replay them to `downstream` after the run.
The replay happens outside the redirected streams so the console output does
not land in the cell buffer.
"""
mutable struct CellLogger <: Logging.AbstractLogger
    downstream::Logging.AbstractLogger
    buffer::Vector{CellLog}
    pending::Vector{Function}
    started::UInt64
    task::Task
    lock::ReentrantLock
end

CellLogger(downstream::Logging.AbstractLogger, started::UInt64) =
    CellLogger(downstream, CellLog[], Function[], started, current_task(), ReentrantLock())

Logging.min_enabled_level(::CellLogger) = Logging.Debug
Logging.shouldlog(::CellLogger, level, _module, group, id) = true
Logging.catch_exceptions(::CellLogger) = true

function log_level_symbol(level)
    level == Logging.Debug && return :debug
    level == Logging.Info && return :info
    level == Logging.Warn && return :warn
    level == Logging.Error && return :error
    return Symbol(lowercase(string(level)))
end

function log_message_text(message)
    text = try
        string(message)
    catch
        "<unprintable log message>"
    end
    length(text) <= MAX_CELL_LOG_CHARS && return String(text)
    return first(text, MAX_CELL_LOG_CHARS) * "… (truncated)"
end

function push_log!(logger::CellLogger, record::CellLog)
    lock(logger.lock) do
        push!(logger.buffer, record)
        length(logger.buffer) > MAX_CELL_LOGS && popfirst!(logger.buffer)
    end
    return nothing
end

function Logging.handle_message(logger::CellLogger, level, message, _module,
    group, id, file, line; kwargs...)
    # A task started by the cell can inherit this logger. Its records reach the
    # console, but they do not describe the cell's own run.
    if current_task() === logger.task
        elapsed = (time_ns() - logger.started) / 1e9
        push_log!(logger, CellLog(log_level_symbol(level), log_message_text(message), elapsed))
    end

    # Keep the server terminal output. Replay runs after the cell returns so
    # the redirected stderr does not capture the formatted record again.
    try
        if Logging.shouldlog(logger.downstream, level, _module, group, id)
            lock(logger.lock) do
                if length(logger.pending) < MAX_PENDING_LOGS
                    push!(logger.pending, () -> Logging.handle_message(
                        logger.downstream, level, message, _module, group, id, file, line;
                        kwargs...,
                    ))
                end
            end
        end
    catch
    end
    return nothing
end

function append_stream_lines!(logger::CellLogger, text::AbstractString,
    level::Symbol, elapsed::Float64)
    isempty(text) && return nothing
    for line in split(text, '\n'; keepempty=false)
        push_log!(logger, CellLog(level, log_message_text(line), elapsed))
    end
    return nothing
end

function append_stream_logs!(logger::CellLogger, out_text::AbstractString,
    err_text::AbstractString)
    elapsed = (time_ns() - logger.started) / 1e9
    append_stream_lines!(logger, out_text, :info, elapsed)
    append_stream_lines!(logger, err_text, :error, elapsed)
    return nothing
end

function flush_pending_logs!(logger::CellLogger)
    pending = lock(logger.lock) do
        records = copy(logger.pending)
        empty!(logger.pending)
        records
    end
    for forward in pending
        try
            forward()
        catch
        end
    end
    return nothing
end

function close_pipe_write(pipe)
    try
        close(pipe.in)
    catch
    end
    return nothing
end

function read_pipe_text(task)
    try
        return fetch(task)
    catch
        return ""
    end
end

"""
    capture_cell_run(f)

Run `f` with a cell logger and per-cell stdout and stderr buffers. Return
`(result, failure, logs)`. The captured text is echoed to the original streams
after the run so the server console looks the same.
"""
function capture_cell_run(f::Function)
    out_pipe = Pipe()
    err_pipe = Pipe()
    out_reader = @async read(out_pipe.out, String)
    err_reader = @async read(err_pipe.out, String)
    logger = CellLogger(Logging.current_logger(), time_ns())

    result = nothing
    failure = nothing
    lock(CELL_STDIO_LOCK) do
        try
            Logging.with_logger(logger) do
                result = redirect_stdio(f; stdout=out_pipe, stderr=err_pipe)
            end
        catch err
            failure = err isa Exception ? err : ErrorException(sprint(showerror, err))
        finally
            close_pipe_write(out_pipe)
            close_pipe_write(err_pipe)
            out_text = read_pipe_text(out_reader)
            err_text = read_pipe_text(err_reader)
            isempty(out_text) || print(stdout, out_text)
            isempty(err_text) || print(stderr, err_text)
            append_stream_logs!(logger, out_text, err_text)
            flush_pending_logs!(logger)
        end
    end
    return result, failure, logger.buffer
end
