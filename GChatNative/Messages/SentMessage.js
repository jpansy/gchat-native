function (allowedHosts) {
  "use strict";

  // Google Chat in WebKit can leave a message that the user has just sent hidden
  // behind the input box, in Safari too. This scrolls to it. Google can rename the
  // attribute at any time; then nothing happens.
  // A frame without its own address has the origin of the page around it.
  if (!allowedHosts.some((host) => self.origin === `https://${host}`)) return;

  const idAttribute = "data-message-multiplat-item-id";
  const messageSelector = `[${idAttribute}]`;
  const boxSelector = "[contenteditable='true'], [contenteditable='plaintext-only'], textarea";
  const interval = 50;
  /** How long a sent message may take to appear. */
  const maxWait = 5000;
  /** How long a message may grow, for example while a preview loads. */
  const maxGrowth = 2200;
  /** Leaves Google Chat time to scroll by itself. */
  const headStart = 100;

  const isEmpty = (box) => (box.value ?? box.textContent).trim() === "";
  // An edited message has its input box inside the message.
  const isForNewMessages = (box) => !box.closest(messageSelector);
  const idOf = (message) => message.getAttribute(idAttribute);

  const listAround = (element) => {
    for (let parent = element.parentElement; parent; parent = parent.parentElement) {
      if (/auto|scroll/.test(getComputedStyle(parent).overflowY)) return parent;
    }
    return document.scrollingElement;
  };

  /** The list that shares the closest surrounding element with the input box. */
  const listFor = (box) => {
    const lists = new Set([...document.querySelectorAll(messageSelector)].map(listAround));
    for (let parent = box.parentElement; parent; parent = parent.parentElement) {
      for (const list of lists) if (parent.contains(list)) return list;
    }
    return null;
  };

  /** The last new message. Older ones that are loaded above the known ones do not count. */
  const newMessage = (list, known) => {
    const messages = [...list.querySelectorAll(messageSelector)];
    const first = messages.findIndex((message) => known.has(idOf(message)));
    if (first < 0) return null;
    return messages.slice(first).findLast((message) => !known.has(idOf(message))) ?? null;
  };

  const show = (list, message) => {
    const end = list === document.scrollingElement
      ? innerHeight : list.getBoundingClientRect().top + list.clientTop + list.clientHeight;
    const hidden = message.getBoundingClientRect().bottom - end;
    if (hidden <= 1) return;
    const isLast = [...list.querySelectorAll(messageSelector)].at(-1) === message;
    // Behind the last message there can be a little space that belongs to it.
    const rest = list.scrollHeight - list.clientHeight;
    list.scrollBy({ top: isLast ? rest : hidden, behavior: "instant" });
  };

  /** Called before the page learns about the key or the click. */
  const follow = (box) => {
    const list = listFor(box);
    if (!list) return;
    const known = new Set([...list.querySelectorAll(messageSelector)].map(idOf));
    const start = performance.now();
    let appeared = null;

    const stop = () => {
      clearInterval(timer);
      for (const type of ["wheel", "touchmove", "keydown", "mousedown"]) {
        removeEventListener(type, onInput, true);
      }
    };
    const onInput = (event) => {
      if (isScrolling(event, list)) stop();
    };
    const timer = setInterval(() => {
      const now = performance.now();
      if (now - (appeared ?? start) > (appeared === null ? maxWait : maxGrowth)) return stop();
      // The page may also replace the input box after sending.
      if (appeared === null && box.isConnected && !isEmpty(box)) return;
      const message = newMessage(list, known);
      if (!message) return;
      appeared ??= now;
      if (now - appeared >= headStart) show(list, message);
    }, interval);
    for (const type of ["wheel", "touchmove", "keydown", "mousedown"]) {
      addEventListener(type, onInput, { capture: true, passive: true });
    }
  };

  const scrollKeys = ["ArrowUp", "ArrowDown", "PageUp", "PageDown", "Home", "End", " "];
  const scrollBarWidth = 16;
  const isScrolling = (event, list) => {
    if (event.type === "keydown") {
      const isInBox = event.target.closest?.(boxSelector);
      return scrollKeys.includes(event.key) && (!isInBox || event.key.startsWith("Page"));
    }
    if (event.type === "mousedown") {
      return event.target === list
        && event.clientX >= list.getBoundingClientRect().right - scrollBarWidth;
    }
    return list.contains(event.target);
  };

  addEventListener("keydown", (event) => {
    if (event.key !== "Enter" || event.shiftKey || event.isComposing) return;
    const box = event.target.closest?.(boxSelector);
    if (box && isForNewMessages(box) && !isEmpty(box)) follow(box);
  }, true);

  addEventListener("click", () => {
    for (const box of document.querySelectorAll(boxSelector)) {
      if (isForNewMessages(box) && !isEmpty(box)) follow(box);
    }
  }, true);
}
