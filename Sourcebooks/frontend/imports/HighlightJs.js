// Match Pluto's highlight.js approach with only the languages docs need.
import hljs from "https://cdn.jsdelivr.net/npm/@highlightjs/cdn-assets@11.11.1/es/core.min.js";
import julia from "https://cdn.jsdelivr.net/npm/@highlightjs/cdn-assets@11.11.1/es/languages/julia.min.js";
import juliaRepl from "https://cdn.jsdelivr.net/npm/@highlightjs/cdn-assets@11.11.1/es/languages/julia-repl.min.js";

hljs.registerLanguage("julia", julia);
hljs.registerLanguage("julia-repl", juliaRepl);

export default hljs;
