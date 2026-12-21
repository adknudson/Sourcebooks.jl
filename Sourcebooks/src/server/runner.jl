function runner_call(worker, request::SourcebooksRunner.RunnerRequest)
    try
        return Malt.remote_eval_fetch(
            worker,
            :(SourcebooksRunner.handle_request($request)),
        )
    catch err
        throw(worker_call_error(err))
    end
end

function runner_worker_error(error::SourcebooksRunner.RunnerError)
    payload = Dict{String,Any}(
        "kind" => error.code,
        "message" => error.message,
    )
    merge!(payload, error.extra)
    return WorkerActionError(payload)
end

function session_backend(running::RunningSession)
    return function (request)
        return lock(running.worker_lock) do
            project_worker_call(running) do worker
                runner_call(worker, request)
            end
        end
    end
end

"""
    runner_request!(running, request)

Send one typed runner request through the project worker. Expected runner
failures become `WorkerActionError`, and a lost worker becomes `WorkerLostError`.
"""
function runner_request!(running::RunningSession,
    request::SourcebooksRunner.RunnerRequest)
    return lock(running.worker_lock) do
        response = project_worker_call(running) do worker
            runner_call(worker, request)
        end
        response isa SourcebooksRunner.ErrorResponse &&
            throw(runner_worker_error(response.error))
        return response
    end
end
