const SESSION_READ_ACTIONS = Set(("get_output_page", "complete", "docs", "visual_edit_data"))
const SESSION_WRITE_ACTIONS = Set((
    "add_cell",
    "update_cell",
    "format_cell",
    "update_visual_value",
    "run_multiple_cells",
    "delete_cell",
    "move_cell",
    "set_folded",
    "set_disabled",
    "set_sheet_disabled",
    "add_sheet",
    "rename_sheet",
    "delete_sheet",
    "duplicate_sheet",
    "duplicate_folder",
    "duplicate_solution_items",
    "add_folder",
    "delete_folder",
    "delete_solution_items",
    "move_solution_items",
    "set_imports",
    "restart_project",
))

"""
    session_action!(session, kind, data)

Apply one cell, sheet, or import action to a live session and return the extra
reply fields. The project worker calls this function. The server never touches
a session directly.
"""
function session_action!(session::Session, kind::AbstractString, data::AbstractDict)
    if kind == "add_cell"
        sheet = required_string(data, "sheet")
        code = something(optional_string_field(data, "code"), "")
        layer = optional_string_field(data, "layer")
        folded = optional_bool_field(data, "folded")
        disabled = something(optional_bool_field(data, "disabled"), false)
        metadata = optional_dict_field(data, "metadata")
        metadata === nothing || (metadata = validate_cell_metadata(metadata))
        index = optional_int_field(data, "index")
        restore_position = optional_dict_field(data, "restore_position")
        index !== nothing && restore_position !== nothing &&
            throw(ArgumentError("Set either index or restore_position, not both."))
        cell_id = haskey(data, "cell_id") && data["cell_id"] !== nothing ?
            parse_uuid_value(data["cell_id"], "cell id") : uuid4()

        insertion_index = restore_position === nothing ? index :
            cell_restore_index(session, sheet, restore_position)
        add_cell!(session, sheet, code; id=cell_id, layer=layer, folded=folded,
            disabled=disabled, metadata=something(metadata, Dict{String,Any}()),
            index=insertion_index)
        return Dict{String,Any}("cell_id" => string(cell_id))
    elseif kind == "update_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        code = optional_string_field(data, "code")
        layer = optional_string_field(data, "layer")
        folded = optional_bool_field(data, "folded")
        disabled = optional_bool_field(data, "disabled")
        sheet = optional_string_field(data, "sheet")
        metadata = optional_dict_field(data, "metadata")
        metadata_patch = optional_dict_field(data, "metadata_patch")
        metadata !== nothing && metadata_patch !== nothing &&
            throw(ArgumentError("Set either metadata or metadata_patch, not both."))
        metadata === nothing || (metadata = validate_cell_metadata(metadata))
        metadata_patch === nothing || (metadata_patch = validate_cell_metadata(metadata_patch))
        force_run = something(optional_bool_field(data, "force_run"), false)
        format_save = something(optional_bool_field(data, "format"), false)

        existing = get_cell(session, cell_id)
        if format_save
            source = code === nothing ? existing.code : code
            formatted = try_format_code(source)
            formatted === nothing || (code = formatted)
        end
        next_metadata = metadata_patch === nothing ? metadata :
            merge(existing.metadata, metadata_patch)
        unchanged_code = code === nothing || code == existing.code
        unchanged_other = layer === nothing && folded === nothing &&
            disabled === nothing && sheet === nothing && next_metadata === nothing
        if force_run && unchanged_code && unchanged_other && !existing.disabled
            apply_change!(session; seeds=Set{UUID}((cell_id,)))
        else
            update_cell!(session, cell_id;
                code=code,
                layer=layer,
                folded=folded,
                disabled=disabled,
                metadata=next_metadata,
                sheet=sheet,
                force_run=force_run,
            )
        end
        return Dict{String,Any}()
    elseif kind == "format_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        code = optional_string_field(data, "code")
        result = format_cell!(session, cell_id; code=code)
        return Dict{String,Any}(
            "cell_id" => string(cell_id),
            "code" => result.code,
            "changed" => result.changed,
        )
    elseif kind == "update_visual_value"
        name = Symbol(required_string(data, "name"))
        haskey(data, "value") || throw(ArgumentError("Missing field \"value\"."))
        cell_id = set_visual_value!(session, name, data["value"])
        return Dict{String,Any}("cell_id" => string(cell_id))
    elseif kind == "run_multiple_cells"
        updates = get(data, "updates", nothing)
        format_save = something(optional_bool_field(data, "format"), false)
        update_multiple_cells!(session, updates; format_codes=format_save)
        return Dict{String,Any}()
    elseif kind == "delete_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        delete_cell!(session, cell_id)
        return Dict{String,Any}()
    elseif kind == "move_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        index = required_int_field(data, "index")
        sheet = optional_string_field(data, "sheet")
        move_cell!(session, cell_id, index; sheet=sheet)
        return Dict{String,Any}()
    elseif kind == "set_folded"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        folded = required_bool_field(data, "folded")
        set_folded!(session, cell_id, folded)
        return Dict{String,Any}()
    elseif kind == "set_disabled"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        disabled = required_bool_field(data, "disabled")
        set_disabled!(session, cell_id, disabled)
        return Dict{String,Any}()
    elseif kind == "set_sheet_disabled"
        name = required_string(data, "name")
        disabled = required_bool_field(data, "disabled")
        set_sheet_disabled!(session, name, disabled)
        return Dict{String,Any}()
    elseif kind == "add_sheet"
        raw_name = required_string(data, "name")
        sheet_name = normalize_sheet_name(strip(raw_name))
        raw_kind = something(optional_string_field(data, "kind"), "calculation")
        add_sheet!(session, sheet_name; kind=Symbol(raw_kind))
        return Dict{String,Any}("sheet" => sheet_name)
    elseif kind == "rename_sheet"
        name = required_string(data, "name")
        sheet_name = normalize_sheet_name(strip(required_string(data, "new_name")))
        rename_sheet!(session, name, sheet_name)
        return Dict{String,Any}("sheet" => sheet_name)
    elseif kind == "delete_sheet"
        name = required_string(data, "name")
        delete_sheet!(session, name)
        return Dict{String,Any}()
    elseif kind == "duplicate_sheet"
        name = required_string(data, "name")
        new_name = normalize_sheet_name(strip(required_string(data, "new_name")))
        duplicate_sheet!(session, name, new_name)
        return Dict{String,Any}("sheet" => new_name)
    elseif kind == "duplicate_folder"
        name = validate_folder_path(String(strip(required_string(data, "name"))))
        new_name = validate_folder_path(String(strip(required_string(data, "new_name"))))
        duplicate_folder!(session, name, new_name)
        return Dict{String,Any}("folder" => new_name)
    elseif kind == "duplicate_solution_items"
        sheets = string_list_field(data, "sheets")
        folders = string_list_field(data, "folders")
        folder = String(strip(something(optional_string_field(data, "folder"), "")))
        duplicated = duplicate_solution_items!(session; sheets, folders, folder)
        return Dict{String,Any}("duplicated" => duplicated)
    elseif kind == "add_folder"
        name = validate_folder_path(String(strip(required_string(data, "name"))))
        add_folder!(session, name)
        return Dict{String,Any}("folder" => name)
    elseif kind == "delete_folder"
        name = validate_folder_path(String(strip(required_string(data, "name"))))
        recursive = something(optional_bool_field(data, "recursive"), false)
        delete_folder!(session, name; recursive=recursive)
        return Dict{String,Any}()
    elseif kind == "delete_solution_items"
        sheets = string_list_field(data, "sheets")
        folders = string_list_field(data, "folders")
        removed = delete_solution_items!(session; sheets=sheets, folders=folders)
        return Dict{String,Any}("removed_sheets" => removed)
    elseif kind == "move_solution_items"
        sheets = string_list_field(data, "sheets")
        folders = string_list_field(data, "folders")
        folder = String(strip(something(optional_string_field(data, "folder"), "")))
        renamed = move_solution_items!(session; sheets=sheets, folders=folders, folder=folder)
        return Dict{String,Any}("renamed" => renamed)
    elseif kind == "set_imports"
        lines = import_lines_field(data)
        environment_changed = something(optional_bool_field(data, "environment_changed"), false)
        if lines == session.project.imports && (environment_changed || session.import_error !== nothing)
            Base.invokelatest(restart!, session)
        else
            set_imports!(session, lines)
        end
        return Dict{String,Any}()
    elseif kind == "restart_project"
        Base.invokelatest(restart!, session)
        return Dict{String,Any}()
    end
    throw(ArgumentError("Unknown session action $(repr(kind))."))
end

"""
    session_read(session, kind, data)

Answer one read-only request against a live session.
"""
function session_read(session::Session, kind::AbstractString, data::AbstractDict)
    if kind == "get_output_page"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        page = required_int_field(data, "page")
        0 <= page <= div(typemax(Int), TABLE_PAGE_ROWS) ||
            throw(ArgumentError("Invalid page index."))
        cell = get_cell(session, cell_id)
        if is_remote(session)
            visible_cell_output(session, cell) === nothing &&
                throw(ArgumentError("Cell has no table output."))
            response = runner_call_or_error(session,
                SourcebooksRunner.OutputPageRequest(cell_id, page))
            response isa SourcebooksRunner.OutputPageResponse ||
                throw(ArgumentError("The runner did not return an output page."))
            return Dict{String,Any}("type" => "output_page", "output" => response.output)
        end
        value = visible_cell_output(session, cell)
        output = Base.invokelatest() do
            value !== nothing && Tables.istable(value) ||
                throw(ArgumentError("Cell has no table output."))
            return table_output(value, page)
        end
        return Dict{String,Any}("type" => "output_page", "output" => output)
    elseif kind == "complete"
        code = required_string(data, "code")
        offset = required_int_field(data, "pos")
        operators = something(optional_bool_field(data, "operators"), false)
        payload = if is_remote(session)
            response = runner_call_or_error(session,
                SourcebooksRunner.CompleteRequest(code, offset; operators=operators))
            response isa SourcebooksRunner.CompleteResponse ?
                response.payload : Dict{String,Any}()
        else
            Base.invokelatest(
                completions_payload, code, offset, session.workspace, session.root;
                operators=operators,
            )
        end
        response = Dict{String,Any}("type" => "completions")
        merge!(response, payload)
        return response
    elseif kind == "docs"
        # An empty query is a no-op, so the pane can clear without an error.
        query = something(optional_string_field(data, "query"), "")
        payload = if is_remote(session)
            response = runner_call_or_error(session,
                SourcebooksRunner.DocsRequest(query))
            response isa SourcebooksRunner.DocsResponse ?
                response.payload : Dict{String,Any}()
        else
            Base.invokelatest(docs_payload, session.workspace, query)
        end
        response = Dict{String,Any}("type" => "docs")
        merge!(response, payload)
        return response
    elseif kind == "visual_edit_data"
        name = required_string(data, "name")
        return visual_edit_data(session, Symbol(name))
    elseif kind == "print_report"
        names = String[]
        raw_names = get(data, "sheets", nothing)
        if raw_names !== nothing
            raw_names isa AbstractVector || throw(ArgumentError("The field \"sheets\" must be a list."))
            for item in raw_names
                item isa AbstractString || throw(ArgumentError("Each sheet name must be a string."))
                push!(names, String(item))
            end
        end
        selected = [sheet for sheet in ordered_sheets(session) if sheet.kind === :summary]
        isempty(names) || filter!(sheet -> sheet.name in names, selected)
        return Dict{String,Any}(
            "type" => "print_report",
            "report" => Dict{String,Any}(
                "name" => session.project.name,
                "sheets" => [Dict{String,Any}(
                    "name" => sheet.name,
                    "cards" => [print_card_payload(session, cell_id)
                        for cell_id in sheet.display_order],
                ) for sheet in selected],
            ),
        )
    end
    throw(ArgumentError("Unknown session read $(repr(kind))."))
end
