"use strict";

(() => {
  // The host gives this page a dedicated CSP, denies framing and severs openers.
  if (window !== window.top || window.opener) return;
  const form = document.getElementById("request");
  const credential = document.getElementById("credential");
  const confirmation = document.getElementById("confirm");
  const body = document.getElementById("body");
  const submit = document.getElementById("submit");
  const status = document.getElementById("status");
  const result = document.getElementById("result");
  const live = form.dataset.environment === "live";
  const method = form.dataset.method;
  if (method !== "GET" && method !== "POST") return;
  if (method === "GET" && (body || credential || confirmation)) return;
  const target = new URL(form.dataset.target, location.origin);
  if (target.origin !== location.origin || target.username || target.password || target.hash ||
      target.pathname + target.search !== form.dataset.target) return;
  if (credential && location.protocol !== "https:") {
    status.textContent = "A secure HTTPS connection is required.";
    return;
  }
  const clear = () => {
    if (credential) credential.value = "";
    if (confirmation) confirmation.checked = false;
  };
  window.addEventListener("pagehide", clear);
  window.addEventListener("pageshow", clear);

  // Only substitute complete, encoded segments of the registered path.
  // Rebuild every time so optional values can be cleared between requests.
  function getTarget() {
    const url = new URL(target);
    const segments = new Map();
    for (const field of form.querySelectorAll("[data-location]")) {
      const { name, location, kind } = field.dataset;
      const value = field.value;
      if (location === "path") {
        if (!value || value === "." || value === ".." || /[/\\\x00-\x1f\x7f]/.test(value)) {
          throw new Error("Enter a single path segment for " + name + ".");
        }
        segments.set(":" + name, encodeURIComponent(value));
      } else if (location === "query") {
        if (!value && !field.required) continue;
        if (kind === "array") {
          let items;
          try { items = JSON.parse(value); } catch { /* Invalid array below. */ }
          if (!Array.isArray(items) || (field.required && !items.length) ||
              items.some(item => !["string", "number", "boolean"].includes(typeof item))) {
            throw new Error("Enter a JSON array of values for " + name + ".");
          }
          for (const item of items) url.searchParams.append(name, item);
        } else {
          url.searchParams.append(name, value);
        }
      }
    }
    url.pathname = target.pathname.split("/").map(part => {
      if (!part.startsWith(":")) return part;
      if (!segments.has(part)) throw new Error("Missing path parameter.");
      return segments.get(part);
    }).join("/");
    return url;
  }

  form.addEventListener("submit", async event => {
    event.preventDefault();
    if (submit.disabled || (confirmation && !confirmation.checked)) return;
    result.textContent = "";
    let url = target;
    const options = {
      method,
      mode: "same-origin",
      // The outer Preview gate requires a signed grant cookie.
      credentials: live ? "omit" : "same-origin",
      redirect: "error",
      referrerPolicy: "same-origin",
      cache: "no-store"
    };
    try {
      if (method === "GET") {
        url = getTarget();
      } else {
        JSON.parse(body.value);
        options.headers = { "Content-Type": "application/json" };
        if (credential) options.headers.Authorization = "Bearer " + credential.value;
        options.body = body.value;
      }
    } catch (error) {
      status.textContent = method === "GET" ? error.message : "Enter valid JSON before sending.";
      clear();
      return;
    }
    clear();
    submit.disabled = true;
    status.textContent = "Sending request…";
    try {
      const response = await fetch(url, options);
      const text = await response.text();
      status.textContent = "HTTP " + response.status;
      result.textContent = text;
    } catch {
      status.textContent = "The request could not be completed. Redirects are blocked.";
    } finally {
      submit.disabled = false;
    }
  });
  if (credential) credential.disabled = false;
  submit.disabled = false;
  status.textContent = "Ready to send.";
})();
