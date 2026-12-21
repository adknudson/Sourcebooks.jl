/**
 * Choose whether a dragged item drops before or after the hovered item.
 *
 * @param {number} coordinate
 * @param {number} start
 * @param {number} length
 * @returns {"before" | "after"}
 */
export function dropSide(coordinate, start, length) {
  return coordinate < start + length / 2 ? "before" : "after";
}

/**
 * Draw a translucent canvas drag image for a dragged item.
 * Canvas alpha survives the browser drag-image snapshot, so the drop
 * indicator stays visible through the moving item.
 *
 * @param {DataTransfer | null} dataTransfer
 * @param {Element} element
 * @param {{ clientX: number, clientY: number }} event
 * @param {{
 *   label?: string,
 *   icon?: string,
 *   labelSelector?: string,
 *   iconSelector?: string,
 *   maxWidth?: number,
 *   maxHeight?: number,
 * }} [options]
 */
export function setTransparentDragImage(dataTransfer, element, event, options = {}) {
  if (!dataTransfer || typeof dataTransfer.setDragImage !== "function" || !element) return;
  const rect = element.getBoundingClientRect();
  const width = Math.max(1, Math.min(rect.width, options.maxWidth ?? Infinity));
  const height = Math.max(1, Math.min(rect.height, options.maxHeight ?? Infinity));
  const ratio = window.devicePixelRatio || 1;
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(width * ratio));
  canvas.height = Math.max(1, Math.round(height * ratio));
  canvas.style.position = "fixed";
  canvas.style.top = "-10000px";
  canvas.style.left = "-10000px";
  canvas.style.width = `${width}px`;
  canvas.style.height = `${height}px`;
  const context = canvas.getContext("2d");
  if (!context) return;
  context.scale(ratio, ratio);

  const style = getComputedStyle(element);
  const radius = 6;
  context.beginPath();
  if (typeof context.roundRect === "function") {
    context.roundRect(0.5, 0.5, width - 1, height - 1, radius);
  } else {
    context.rect(0.5, 0.5, width - 1, height - 1);
  }
  context.globalAlpha = 0.28;
  context.fillStyle = style.backgroundColor || "#ffffff";
  context.fill();
  context.globalAlpha = 0.45;
  context.strokeStyle = style.borderTopColor || style.color || "#888888";
  context.lineWidth = 1;
  context.stroke();

  const iconSelector = options.iconSelector ||
    ".sb-tab-kind-icon, .sb-group-tab-kind, .sb-value-grid-drag";
  const labelSelector = options.labelSelector ||
    ".sb-tab-name, .sb-group-tab-name";
  const iconElement = element.querySelector(iconSelector);
  const labelElement = element.querySelector(labelSelector);
  const icon = options.icon ?? iconElement?.textContent?.trim() ?? "";
  const label = options.label ?? labelElement?.textContent?.trim() ??
    element.textContent?.trim() ?? "";
  const labelStyle = labelElement ? getComputedStyle(labelElement) : style;
  context.globalAlpha = 0.55;
  context.fillStyle = style.color || "#555555";
  context.textBaseline = "middle";
  let x = 12;
  if (icon) {
    context.font = `600 12px ${style.fontFamily || "monospace"}`;
    context.fillText(icon, x, height / 2);
    x += 18;
  }
  context.font = labelStyle.font ||
    `600 ${labelStyle.fontSize || "12px"} ${labelStyle.fontFamily || "monospace"}`;
  context.fillText(label, x, height / 2);

  document.body.appendChild(canvas);
  dataTransfer.setDragImage(
    canvas,
    Math.max(0, event.clientX - rect.left),
    Math.max(0, event.clientY - rect.top),
  );
  setTimeout(() => canvas.remove(), 1000);
}
