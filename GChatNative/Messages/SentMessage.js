function (allowedHosts) {
  "use strict";

  // Google Chat in WebKit can leave a message that the user has just sent hidden
  // behind the input box, in Safari too. This scrolls to it, but gives way when the
  // page scrolls by itself. Google can rename the attribute at any time; then nothing
  // happens.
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
  /** How long to wait in total for a list that does not stop moving. */
  const maxUnrest = 3000;
  /** The page has stopped scrolling when the list did not move or grow for this long. */
  const calm = 150;
  /** When to try again after the page has moved the list back. */
  const secondTry = 2000;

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

  /** How much of the message is out of view below. */
  const hiddenPart = (list, message) => {
    const end = list === document.scrollingElement
      ? innerHeight : list.getBoundingClientRect().top + list.clientTop + list.clientHeight;
    return message.getBoundingClientRect().bottom - end;
  };

  const show = (list, message) => {
    const isLast = [...list.querySelectorAll(messageSelector)].at(-1) === message;
    // Behind the last message there can be a little space that belongs to it.
    const rest = list.scrollHeight - list.clientHeight;
    list.scrollBy({ top: isLast ? rest : hiddenPart(list, message), behavior: "instant" });
  };

  /** The run that scrolls each list, as { id, stop, isDone }. The id is that of its message. */
  const shown = new WeakMap();
  /** The last run for each input box, as { stop, isWaiting }. */
  const waiting = new WeakMap();

  const contains = (list, id) => list.querySelector(`[${idAttribute}="${CSS.escape(id)}"]`) !== null;

  /** Whether another run takes care of this message, also while the page replaces it. */
  const isTaken = (list, id) => {
    const other = shown.get(list);
    return !!other && (other.id === id || (!other.isDone && !contains(list, other.id)));
  };

  /** Called before the page learns about the key or the click. */
  const follow = (box) => {
    const list = listFor(box);
    if (!list) return;
    const known = new Set([...list.querySelectorAll(messageSelector)].map(idOf));
    const start = performance.now();
    let appeared = null;
    let run = null;
    let last = null;
    let lastChange = 0;
    /** Where this script has scrolled to. */
    let target = null;
    let wasMovedBack = false;

    const stop = () => {
      clearInterval(timer);
      wait.isWaiting = false;
      if (run) run.isDone = true;
      for (const type of ["wheel", "touchmove", "keydown", "mousedown"]) {
        removeEventListener(type, onInput, true);
      }
    };
    const onInput = (event) => {
      if (isScrolling(event, list)) stop();
    };

    // Several clicks with the same draft send only one message.
    const previous = waiting.get(box);
    if (previous?.isWaiting) previous.stop();
    const wait = { stop, isWaiting: true };
    waiting.set(box, wait);

    const isCalm = (now) => {
      const state = [list.scrollTop, list.scrollHeight, list.clientHeight].join();
      if (state !== last) lastChange = now;
      last = state;
      return now - lastChange >= calm;
    };

    /** The end of the list also moves up when the list gets shorter. That is no conflict. */
    const isMovedBack = () =>
      target !== null && list.scrollTop < Math.min(target, list.scrollHeight - list.clientHeight) - 1;

    const timer = setInterval(() => {
      const now = performance.now();
      if (appeared === null && now - start > maxWait) return stop();
      // The page may also replace the input box after sending.
      if (appeared === null && box.isConnected && !isEmpty(box)) return;
      wait.isWaiting = false;
      const message = newMessage(list, known);
      if (appeared === null) {
        if (!message || isTaken(list, idOf(message))) return;
        shown.get(list)?.stop();
        run = { id: idOf(message), stop, isDone: false };
        shown.set(list, run);
        appeared = now;
      }
      const age = now - appeared;
      const isListCalm = isCalm(now);
      if (message) {
        // A second message has its own run, which takes over when it appears.
        if (!contains(list, run.id)) run.id = idOf(message);
        const isHidden = hiddenPart(list, message) > 1;
        if (isHidden && isMovedBack()) wasMovedBack = true;
        // Scrolling against the page would make the list jump back and forth.
        if (isHidden && isListCalm && (!wasMovedBack || age >= secondTry)) {
          show(list, message);
          target = list.scrollTop;
          if (wasMovedBack) return stop();
        }
      }
      if (age > (isListCalm ? maxGrowth : maxUnrest)) stop();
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
