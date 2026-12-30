function (allowedHosts) {
  "use strict";

  // Google Chat scrolls to a message that the user has just sent, and replaces its element
  // about half a second later. In WebKit the list then slides back by the height of the
  // message and hides it, in Safari too. This keeps the list from sliding back. Google can
  // rename the attribute at any time; then nothing happens.
  // A frame without its own address has the origin of the page around it.
  if (!allowedHosts.some((host) => self.origin === `https://${host}`)) return;

  const idAttribute = "data-message-multiplat-item-id";
  const messageSelector = `[${idAttribute}]`;
  const boxSelector = "[contenteditable='true'], [contenteditable='plaintext-only'], textarea";
  const interval = 50;
  /** How long a sent message may take to appear. */
  const maxWait = 5000;
  /** How long to hold the height after the page has replaced the message. */
  const holdAfterReplacing = 500;
  /** The longest time to hold the height, counted from sending. */
  const maxHold = 9500;
  /** When to look whether the message is visible. Until then it may grow, for example while
      a preview loads. */
  const lookAfter = 2200;
  const lookUntil = 4900;
  /** A message that slid back can be hidden by a little more than its height. */
  const tolerance = 20;
  /** The page has stopped scrolling when the list did not move or grow for this long. */
  const calm = 300;

  // An input box without text can still hold characters without a width.
  const isEmpty = (box) => /^[\s\u200B\uFEFF]*$/.test(box.value ?? box.textContent);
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

  /** The elements whose height is held, each with the number of runs that need it. */
  const held = new WeakMap();

  /**
   * Keeps the element around all messages from getting shorter, also for the moment in which
   * the page replaces a message. Returns a function that ends this.
   */
  const holdHeight = (list) => {
    const messages = list.querySelectorAll(messageSelector);
    let area = messages[0]?.parentElement;
    while (area && !area.contains(messages[messages.length - 1])) area = area.parentElement;
    // A single message does not show which element is around all of them.
    if (messages.length < 2 || area === list || !list.contains(area)) return () => {};

    let entry = held.get(area);
    if (!entry) {
      /** What the page has set itself, and what this script has set. */
      let original = area.style.minHeight;
      let own = null;
      const keep = () => {
        if (area.offsetHeight === 0) return;
        if (own !== null && area.style.minHeight !== own) original = area.style.minHeight;
        area.style.minHeight = getComputedStyle(area).height;
        own = area.style.minHeight;
      };
      const observer = new ResizeObserver(keep);
      // On a busy Mac there can be no frame between a new message and its replacement, and
      // only this one notices the new height.
      const changes = new MutationObserver(keep);
      keep();
      observer.observe(area);
      changes.observe(area, { childList: true, subtree: true });
      entry = {
        runs: 0,
        end: () => {
          observer.disconnect();
          changes.disconnect();
          held.delete(area);
          if (area.style.minHeight !== own) return;
          area.style.minHeight = original;
          if (area.getAttribute("style") === "") area.removeAttribute("style");
        },
      };
      held.set(area, entry);
    }
    entry.runs++;
    let isReleased = false;
    return () => {
      if (isReleased) return;
      isReleased = true;
      if (--entry.runs === 0) entry.end();
    };
  };

  /** The last run for each list, as { id, isDone, leaveScrolling }. The id is that of its message. */
  const shown = new WeakMap();
  /** The last run for each input box, as { stop, isWaiting }. */
  const waiting = new WeakMap();

  const find = (list, id) => list.querySelector(`[${idAttribute}="${CSS.escape(id)}"]`);

  /** Whether another run takes care of this message, also while the page replaces it. */
  const isTaken = (list, id) => {
    const other = shown.get(list);
    return !!other && (other.id === id || (!other.isDone && !find(list, other.id)));
  };

  /** Called before the page learns about the key or the click. */
  const follow = (box) => {
    const list = listFor(box);
    if (!list) return;
    const known = new Set([...list.querySelectorAll(messageSelector)].map(idOf));
    const start = performance.now();
    // The page may replace something as soon as it learns about the key or the click.
    let release = holdHeight(list);
    /** Whether the height is held, or will be once the page has sent the message. */
    let isHolding = true;
    let appeared = null;
    let run = null;
    /** The element of the message, and when the page has replaced it. */
    let element = null;
    let replaced = null;
    let wasVisible = false;
    /** Whether this run has nothing to scroll anymore. */
    let hasLooked = false;
    let last = null;
    let lastChange = 0;

    const letGo = () => {
      release?.();
      release = null;
    };
    const endHold = () => {
      isHolding = false;
      letGo();
    };
    const stop = () => {
      clearInterval(timer);
      endHold();
      wait.isWaiting = false;
      if (run) run.isDone = true;
      removeEventListener("resize", endHold);
      for (const type of ["wheel", "touchmove", "keydown", "mousedown"]) {
        removeEventListener(type, onInput, true);
      }
    };
    const onInput = (event) => {
      if (isScrolling(event, list)) hasLooked = true;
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

    /** Scrolls to the message if the page has not done it. */
    const look = (message) => {
      const hidden = hiddenPart(list, message);
      // If the message was visible and is far away now, something led the user elsewhere.
      const isElsewhere = wasVisible && hidden > message.offsetHeight + tolerance;
      if (hidden > 1 && !isElsewhere) show(list, message);
    };

    const timer = setInterval(() => {
      const now = performance.now();
      if (appeared === null && now - start > maxWait) return stop();
      // The page may also replace the input box after sending.
      if (appeared === null && box.isConnected && !isEmpty(box)) return letGo();
      wait.isWaiting = false;
      // One message can be missing because it was deleted. Without several of them, the list
      // shows something else, for example another conversation, and needs its own height.
      const present = new Set([...list.querySelectorAll(messageSelector)].map(idOf));
      if ([...known].filter((id) => !present.has(id)).length > 1) endHold();
      if (isHolding) release ??= holdHeight(list);
      const message = newMessage(list, known);
      if (appeared === null) {
        if (!message || isTaken(list, idOf(message))) return;
        // The run before this one only holds the height until its own message is replaced.
        shown.get(list)?.leaveScrolling();
        run = { id: idOf(message), isDone: false, leaveScrolling: () => { hasLooked = true; } };
        shown.set(list, run);
        appeared = now;
      }

      let own = find(list, run.id);
      if (!own && message && shown.get(list) === run) {
        own = message;
        run.id = idOf(message);
      }
      if (own && own !== element) {
        if (element) replaced = now;
        element = own;
      }
      if (now - start >= maxHold || (replaced !== null && now - replaced >= holdAfterReplacing)) endHold();

      const age = now - appeared;
      const isListCalm = isCalm(now);
      if (message && hiddenPart(list, message) <= 1) wasVisible = true;
      if (!hasLooked && message && age >= lookAfter && isListCalm) {
        hasLooked = true;
        look(message);
      }
      if (age >= lookUntil) hasLooked = true;
      if (hasLooked && !isHolding) stop();
    }, interval);
    addEventListener("resize", endHold);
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

  /** Whether the click is on a message or in a list, for example to open a thread. */
  const isInMessages = (target, box) => {
    if (target.closest?.(messageSelector)) return true;
    const list = target.querySelector?.(messageSelector) ? target : listAround(target);
    return !list.contains(box) && list.querySelector(messageSelector) !== null;
  };

  addEventListener("click", ({ target }) => {
    for (const box of document.querySelectorAll(boxSelector)) {
      if (isForNewMessages(box) && !isEmpty(box) && !isInMessages(target, box)) follow(box);
    }
  }, true);
}
