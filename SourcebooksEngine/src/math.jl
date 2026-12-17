# Wrap inline formulas in a tex span so the browser MathJax pass finds them.
function Markdown.htmlinline(io::IO, x::Markdown.LaTeX)
    Markdown.withtag(io, :span, :class => "tex") do
        print(io, '$')
        Markdown.htmlesc(io, x.formula)
        print(io, '$')
    end
end

# Display formulas get a paragraph wrapper with the same MathJax marker.
function Markdown.html(io::IO, x::Markdown.LaTeX)
    Markdown.withtag(io, :p, :class => "tex") do
        print(io, '$', '$')
        Markdown.htmlesc(io, x.formula)
        print(io, '$', '$')
    end
end
