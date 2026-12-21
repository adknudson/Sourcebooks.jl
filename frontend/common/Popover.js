import { useLayoutEffect, useRef } from "preact/hooks";

const VIEWPORT_MARGIN = 8;
const ANCHOR_GAP = 4;

/**
 * Place one open menu against its anchor and keep it inside the viewport.
 *
 * The menu prefers to sit below the anchor. If that space is too short, it
 * moves above. `align` picks the horizontal edge that lines up with the anchor:
 * "end" matches right edges, "start" matches left edges. When the menu is
 * taller than the viewport, the height is capped and the menu scrolls.
 *
 * The caller must give the menu the `.sb-popover-menu` class. That class keeps
 * the menu hidden until this function runs, so the first paint never shows the
 * menu at its unmeasured position.
 *
 * @param {Element} anchor
 * @param {HTMLElement} menu
 * @param {"start" | "end"} [align]
 */
export function positionPopover(anchor, menu, align = "end") {
  const anchorRect = anchor.getBoundingClientRect();
  const viewportWidth = window.innerWidth;
  const viewportHeight = window.innerHeight;
  const maxWidth = Math.max(0, viewportWidth - 2 * VIEWPORT_MARGIN);
  const maxHeight = Math.max(0, viewportHeight - 2 * VIEWPORT_MARGIN);

  // Clear an earlier clamp before measuring, so a reopened menu reports its
  // natural size instead of the size that the last viewport allowed.
  menu.style.width = "";
  menu.style.minWidth = "";
  menu.style.maxWidth = "";
  menu.style.maxHeight = "";
  menu.style.overflowY = "";
  const natural = menu.getBoundingClientRect();
  const width = Math.min(natural.width, maxWidth);
  const height = Math.min(natural.height, maxHeight);

  let left = align === "end" ? anchorRect.right - width : anchorRect.left;
  left = Math.min(Math.max(left, VIEWPORT_MARGIN), viewportWidth - VIEWPORT_MARGIN - width);

  let top = anchorRect.bottom + ANCHOR_GAP;
  if (top + height > viewportHeight - VIEWPORT_MARGIN) {
    const above = anchorRect.top - ANCHOR_GAP - height;
    // When neither side fits, pin the menu to the viewport bottom and let the
    // capped height carry the scroll.
    top =
      above >= VIEWPORT_MARGIN
        ? above
        : Math.max(VIEWPORT_MARGIN, viewportHeight - VIEWPORT_MARGIN - height);
  }

  if (natural.width > maxWidth) {
    menu.style.width = `${maxWidth}px`;
    menu.style.minWidth = "0px";
  }
  menu.style.maxWidth = `${maxWidth}px`;
  if (natural.height > maxHeight) {
    menu.style.maxHeight = `${maxHeight}px`;
    menu.style.overflowY = "auto";
  }
  menu.style.position = "fixed";
  menu.style.left = `${Math.round(left)}px`;
  menu.style.top = `${Math.round(top)}px`;
  menu.style.visibility = "visible";
}

/**
 * Track one menu and keep it inside the viewport while it is open.
 *
 * The anchor is the element just before the menu in the DOM, which is the
 * trigger button for every popover. The position updates on window resize and
 * on any scroll, including a scroll inside the tab list.
 *
 * @param {boolean} open
 * @param {"start" | "end"} [align]
 * @param {string | null} [menuKey] Change this when the open menu moves to a
 *   different element, such as another sheet tab, so the positioner reruns.
 * @returns {import("preact").RefObject<HTMLDivElement>}
 */
export function usePopoverPosition(open, align = "end", menuKey = null) {
  const menuRef = useRef(/** @type {HTMLDivElement | null} */ (null));

  useLayoutEffect(() => {
    if (!open) return;
    const menu = menuRef.current;
    if (!menu) return;
    const anchor = /** @type {Element | null} */ (
      menu.previousElementSibling ?? menu.parentElement
    );
    if (!anchor) return;
    const update = () => positionPopover(anchor, menu, align);
    update();
    window.addEventListener("resize", update);
    window.addEventListener("scroll", update, true);
    return () => {
      window.removeEventListener("resize", update);
      window.removeEventListener("scroll", update, true);
    };
  }, [open, align, menuKey]);

  return menuRef;
}
