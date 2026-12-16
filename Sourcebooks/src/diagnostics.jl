"""
    utf16_offset(code, byte_count)

Return the number of UTF-16 code units in the first `byte_count` UTF-8 bytes of
`code`. CodeMirror positions count UTF-16 code units, so an astral character
counts as two.
"""
function utf16_offset(code::AbstractString, byte_count::Integer)
    text = String(code)
    remaining = clamp(Int(byte_count), 0, ncodeunits(text))
    offset = 0
    consumed = 0
    for character in text
        size = ncodeunits(character)
        consumed + size > remaining && break
        consumed += size
        offset += codepoint(character) <= 0xffff ? 1 : 2
        consumed == remaining && break
    end
    return offset
end

function diagnostic_offsets(code::AbstractString, first_byte::Integer, last_byte::Integer)
    text = String(code)
    nbytes = ncodeunits(text)
    first = clamp(Int(first_byte), 1, nbytes + 1)
    last = clamp(Int(last_byte), 0, nbytes)
    start = utf16_offset(text, first - 1)
    first > last && return (start, start)
    stop = utf16_offset(text, last)
    return (start, max(start, stop))
end

"""
    syntax_diagnostics(code)

Parse one cell with `JuliaSyntax` and return its syntax diagnostics as editor
records. Each record has `from` and `to` UTF-16 offsets, a `severity`, and a
`message`. The parser reports incomplete input and unmatched delimiters.
"""
function syntax_diagnostics(code::AbstractString)
    text = String(code)
    stream = JuliaSyntax.ParseStream(text)
    JuliaSyntax.parse!(stream; rule=:all)
    diagnostics = Dict{String,Any}[]
    for diagnostic in stream.diagnostics
        from, to = diagnostic_offsets(text, diagnostic.first_byte, diagnostic.last_byte)
        push!(diagnostics, Dict{String,Any}(
            "from" => from,
            "to" => to,
            "severity" => String(diagnostic.level),
            "message" => String(diagnostic.message),
        ))
    end
    return diagnostics
end
