// Returns the selected text of this frame and what the page says about its
// message, or null without a selection. Google can rename these attributes at
// any time; then the values are missing and the app falls back to less.

const selection = getSelection();
const text = selection?.toString() ?? "";
if (text.trim() === "") return null;

const elementOf = (node) => (node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement);
const messageSelector = "[data-message-multiplat-item-id]";
const range = selection.getRangeAt(0);
let origin = elementOf(range.commonAncestorContainer);

// A triple click also selects the empty start of the next element. That still
// counts as a selection within one message.
const first = elementOf(range.startContainer)?.closest(messageSelector);
if (first && !first.contains(range.endContainer)) {
  const rest = range.cloneRange();
  rest.setStartAfter(first);
  if (rest.toString().trim() === "") origin = first;
}

const message = origin?.closest(messageSelector);
const group = origin?.closest("[data-group-id]");
const groupID = group?.getAttribute("data-group-id") || null;

const spaceName = () => {
  if (!groupID) return null;
  const labelled = origin.closest("[data-group-id][aria-label]");
  if (labelled) return labelled.getAttribute("aria-label");
  const documents = [document];
  try {
    if (window.top !== window) documents.push(window.top.document);
  } catch {
    // The frame around this one belongs to another site.
  }
  const matches = documents.flatMap((page) =>
    [...page.querySelectorAll(`[data-group-id="${CSS.escape(groupID)}"]`)]);
  return matches.find((element) => element.getAttribute("aria-label"))?.getAttribute("aria-label")
    ?? matches.map((element) => element.querySelector("bdi")?.textContent).find(Boolean)
    ?? null;
};

return {
  text,
  isFocused: document.hasFocus(),
  groupID,
  threadID: origin?.closest("[data-topic-id]")?.getAttribute("data-topic-id") || null,
  messageID: message?.getAttribute("data-id") || null,
  spaceName: spaceName(),
  sender: message?.querySelector("[data-message-id][data-name]")?.getAttribute("data-name") || null,
};
