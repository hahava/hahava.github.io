document.addEventListener("DOMContentLoaded", function () {
    mermaid.initialize({ startOnLoad: false, theme: matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "default" });
    mermaid.run({ querySelector: ".language-mermaid" });
});
