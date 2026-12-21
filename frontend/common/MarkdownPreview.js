/**
 * Resolve Markdown links and image sources against the open project file.
 *
 * Relative references resolve from the Markdown file's directory. References
 * that start with `/` resolve from the project root. Both forms are clamped to
 * the project root so a preview never links outside the project.
 */

const LINK_SCHEMES = /^(?:https?:|mailto:)/i;
const IMAGE_SCHEMES = /^(?:https?:|data:image\/)/i;
const URL_SCHEME = /^[A-Za-z][A-Za-z0-9+.-]*:/;

function splitReference(reference) {
  const value = String(reference || "").trim();
  const query = value.indexOf("?");
  const hash = value.indexOf("#");
  const cuts = [query, hash].filter((index) => index >= 0);
  const cut = cuts.length === 0 ? value.length : Math.min(...cuts);
  return { path: value.slice(0, cut), suffix: value.slice(cut) };
}

function resolveProjectPath(markdownPath, rawPath) {
  const rooted = rawPath.startsWith("/");
  const withoutSlash = rooted ? rawPath.slice(1) : rawPath;
  if (!withoutSlash || withoutSlash.includes("\\")) return null;
  let segments;
  try {
    segments = withoutSlash.split("/").map((segment) => decodeURIComponent(segment));
  } catch {
    return null;
  }
  if (segments.some((segment) => segment.includes("/") || segment.includes("\\"))) return null;
  const base = rooted ? [] : String(markdownPath || "").split("/").slice(0, -1);
  const parts = [...base];
  for (const segment of segments) {
    if (!segment || segment === ".") continue;
    if (segment === "..") {
      if (parts.length === 0) return null;
      parts.pop();
      continue;
    }
    parts.push(segment);
  }
  return parts.length > 0 ? parts.join("/") : null;
}

/**
 * Classify one Markdown link target.
 *
 * @param {string} markdownPath
 * @param {string} href
 * @returns {{ kind: "external", href: string } | { kind: "anchor", href: string } |
 *   { kind: "project", path: string } | { kind: "invalid" }}
 */
export function resolveMarkdownTarget(markdownPath, href) {
  const value = String(href || "").trim();
  if (!value) return { kind: "invalid" };
  if (value.startsWith("#")) return { kind: "anchor", href: value };
  if (value.startsWith("//")) {
    return { kind: "external", href: value };
  }
  if (URL_SCHEME.test(value)) {
    return LINK_SCHEMES.test(value) ? { kind: "external", href: value } : { kind: "invalid" };
  }
  const { path } = splitReference(value);
  const projectPath = resolveProjectPath(markdownPath, path);
  if (projectPath === null) return { kind: "invalid" };
  return { kind: "project", path: projectPath };
}

/**
 * Classify one Markdown image source.
 *
 * @param {string} markdownPath
 * @param {string} source
 * @returns {{ kind: "external", src: string } | { kind: "project", path: string } |
 *   { kind: "invalid" }}
 */
export function resolveMarkdownImage(markdownPath, source) {
  const value = String(source || "").trim();
  if (!value) return { kind: "invalid" };
  if (value.startsWith("//")) return { kind: "external", src: value };
  if (URL_SCHEME.test(value)) {
    return IMAGE_SCHEMES.test(value) ? { kind: "external", src: value } : { kind: "invalid" };
  }
  const { path } = splitReference(value);
  const projectPath = resolveProjectPath(markdownPath, path);
  if (projectPath === null) return { kind: "invalid" };
  return { kind: "project", path: projectPath };
}

/**
 * Build the authenticated URL for one project image.
 *
 * @param {string} sessionId
 * @param {string} path
 * @returns {string}
 */
export function markdownFileUrl(sessionId, path) {
  return `/api/sessions/${encodeURIComponent(sessionId)}/file?path=${encodeURIComponent(path)}`;
}

/**
 * Rewrite relative links and images inside one sanitized preview container.
 *
 * @param {Element} root
 * @param {{ path: string, sessionId: string }} options
 */
export function prepareMarkdownDom(root, { path, sessionId }) {
  for (const image of root.querySelectorAll("img")) {
    const source = image.getAttribute("src") || "";
    const target = resolveMarkdownImage(path, source);
    if (target.kind === "project") {
      image.setAttribute("src", markdownFileUrl(sessionId, target.path));
    } else if (target.kind === "external") {
      image.setAttribute("src", target.src);
    } else {
      image.removeAttribute("src");
    }
    if (!image.getAttribute("alt")) image.setAttribute("alt", "Image");
  }
  for (const link of root.querySelectorAll("a")) {
    const href = link.getAttribute("href") || "";
    const target = resolveMarkdownTarget(path, href);
    link.removeAttribute("data-sb-project-path");
    if (target.kind === "project") {
      link.setAttribute("href", "#");
      link.setAttribute("data-sb-project-path", target.path);
    } else if (target.kind === "external") {
      link.setAttribute("href", target.href);
      link.setAttribute("target", "_blank");
      link.setAttribute("rel", "noreferrer noopener");
    } else if (target.kind === "anchor") {
      link.setAttribute("href", target.href);
    } else {
      link.removeAttribute("href");
      link.setAttribute("aria-disabled", "true");
    }
  }
}
