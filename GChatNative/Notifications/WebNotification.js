function (handlerName, initialPermission, allowedHosts) {
  "use strict";

  // Leave all other pages, such as the sign-in pages, unchanged.
  if (location.protocol !== "https:" || !allowedHosts.includes(location.hostname)) return;
  const handler = window.webkit?.messageHandlers?.[handlerName];
  if (!handler) return;

  const maxOpen = 200;
  const open = new Map();
  let permission = initialPermission;

  // A failed message must not cause an unhandled rejection in the page.
  const send = (message) => handler.postMessage(message).catch(() => null);

  // Report the first use of each API, to find out why notifications are missing.
  const reported = new Set();
  const report = (api) => {
    if (reported.has(api)) return;
    reported.add(api);
    send({ type: "used", api });
  };

  class Notification extends EventTarget {
    #identifier;

    static get permission() {
      report("permission");
      return permission;
    }
    static get maxActions() { return 0; }

    static async requestPermission(callback) {
      report("requestPermission");
      permission = (await send({ type: "requestPermission" })) ?? permission;
      if (typeof callback === "function") callback(permission);
      return permission;
    }

    constructor(title, options = {}) {
      if (arguments.length === 0) throw new TypeError("Not enough arguments");
      super();
      report("Notification");
      options = options ?? {};
      this.title = String(title);
      this.body = String(options.body ?? "");
      this.tag = String(options.tag ?? "");
      this.icon = String(options.icon ?? "");
      this.data = options.data ?? null;
      this.silent = options.silent ?? null;
      this.onclick = this.onclose = this.onerror = this.onshow = null;

      // Notifications with the same tag replace each other.
      this.#identifier = this.tag ? `tag:${this.tag}` : `id:${crypto.randomUUID()}`;

      if (permission !== "granted") {
        queueMicrotask(() => this.#emit("error"));
        return;
      }
      open.delete(this.#identifier);
      open.set(this.#identifier, () => this.#emit("click"));
      if (open.size > maxOpen) open.delete(open.keys().next().value);
      send({
        type: "show",
        identifier: this.#identifier,
        title: this.title,
        body: this.body,
        silent: this.silent === true,
      }).then(() => this.#emit("show"));
    }

    close() {
      if (!open.delete(this.#identifier)) return;
      send({ type: "close", identifier: this.#identifier });
      this.#emit("close");
    }

    #emit(type) {
      const event = new Event(type, { cancelable: true });
      const listener = this[`on${type}`];
      if (typeof listener === "function") {
        this.addEventListener(type, listener, { once: true });
      }
      this.dispatchEvent(event);
    }
  }

  window.addEventListener(`${handlerName}.click`, (event) => open.get(event.detail)?.());

  Object.defineProperty(window, "Notification", {
    value: Notification, configurable: true, writable: true,
  });

  // Pages may ask for the permission here instead.
  const permissions = navigator.permissions;
  if (permissions) {
    const query = permissions.query.bind(permissions);
    permissions.query = (descriptor) => {
      if (descriptor?.name !== "notifications") return query(descriptor);
      report("permissions.query");
      const status = new EventTarget();
      status.name = "notifications";
      status.onchange = null;
      Object.defineProperty(status, "state", {
        get: () => (permission === "default" ? "prompt" : permission),
      });
      return Promise.resolve(status);
    };
  }

  if (window.ServiceWorkerRegistration) {
    ServiceWorkerRegistration.prototype.showNotification = async function (title, options) {
      report("showNotification");
      new Notification(title, options);
    };
  }
}
