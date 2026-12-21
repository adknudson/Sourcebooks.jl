const MAX_MARKDOWN_PREVIEW_BYTES = 2 * 1_048_576

"""
    markdown_preview_html(text)

Render one Markdown document to HTML for the file preview. The browser sanitizes
the result before inserting it into the page.
"""
function markdown_preview_html(text::AbstractString)
    markdown = Markdown.parse(String(text))
    html = sprint(show, MIME"text/html"(), markdown)
    ncodeunits(html) <= MAX_MARKDOWN_PREVIEW_BYTES || throw(ArgumentError(
        "The rendered Markdown is larger than $(MAX_MARKDOWN_PREVIEW_BYTES) bytes.",
    ))
    return html
end
