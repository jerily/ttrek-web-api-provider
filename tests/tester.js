"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const script = fs.readFileSync(path.join(__dirname, "../templates/tester.js"), "utf8");

function page({ keyed = false, counter = false, environment = "live", target = "/api", method = "POST", fields = [] } = {}) {
  const calls = [];
  let send;
  const elements = {
    request: {
      dataset: { environment, target, method },
      querySelectorAll() { return fields; },
      addEventListener(name, callback) { if (name === "submit") send = callback; }
    },
    body: method === "POST" ? { value: '{"query":1}' } : null,
    submit: { disabled: true },
    status: {},
    result: {},
    credential: keyed ? { value: "private-token", disabled: true } : null,
    confirm: counter ? { checked: false } : null
  };
  const window = { addEventListener() {} };
  window.top = window;
  vm.runInNewContext(script, {
    document: { getElementById: name => elements[name] },
    window, URL, location: new URL("https://service.test"),
    async fetch(url, options) {
      if (keyed) assert.equal(elements.credential.value, "");
      calls.push({ url, options });
      return { status: 200, text: async () => "<img onerror=alert()>" };
    }
  });
  return { elements, calls, send: () => send({ preventDefault() {} }) };
}

async function run() {
  const keyed = page({ keyed: true, counter: true });
  await keyed.send();
  assert.equal(keyed.calls.length, 0);
  keyed.elements.confirm.checked = true;
  await keyed.send();
  assert.equal(keyed.calls.length, 1);
  const { url, options } = keyed.calls[0];
  assert.equal(url.href, "https://service.test/api");
  assert.equal(options.credentials, "omit");
  assert.equal(options.redirect, "error");
  assert.equal(options.mode, "same-origin");
  assert.equal(options.cache, "no-store");
  assert.equal(options.method, "POST");
  assert.equal(options.headers.Authorization, "Bearer private-token");
  assert.equal(keyed.elements.confirm.checked, false);
  assert.equal(keyed.elements.result.textContent, "<img onerror=alert()>");
  assert.equal(keyed.elements.result.innerHTML, undefined);

  const publicApi = page();
  await publicApi.send();
  assert.equal(publicApi.calls[0].options.headers.Authorization, undefined);
  const preview = page({ environment: "preview" });
  await preview.send();
  assert.equal(preview.calls[0].options.credentials, "same-origin");
  const invalid = page({ keyed: true });
  invalid.elements.body.value = "{";
  await invalid.send();
  assert.equal(invalid.calls.length, 0);
  assert.equal(invalid.elements.credential.value, "");
  for (const target of ["//evil.test/path", "/a/../b", "/api#evil", "https://other.test"]) {
    assert.equal(page({ target }).elements.submit.disabled, true);
  }
  const name = { dataset: { location: "path", name: "name" }, value: "café ?#&" };
  const query = { dataset: { location: "query", name: "q" }, value: "a&b=1 +" };
  const tags = { dataset: { location: "query", name: "tag", kind: "array" }, value: '["one","two"]' };
  const lookup = page({ method: "GET", target: "/items/:name", fields: [name, query, tags] });
  await lookup.send();
  const first = lookup.calls[0];
  assert.equal(first.url.pathname, "/items/caf%C3%A9%20%3F%23%26");
  assert.equal(first.url.searchParams.get("q"), query.value);
  assert.deepEqual(first.url.searchParams.getAll("tag"), ["one", "two"]);
  assert.equal(first.options.method, "GET");
  assert.equal(first.options.credentials, "omit");
  assert.equal(first.options.redirect, "error");
  assert.equal(first.options.body, undefined);
  assert.equal(first.options.headers, undefined);
  query.value = tags.value = "";
  await lookup.send();
  assert.equal(lookup.calls[1].url.search, "");
  for (name.value of ["", ".", "..", "/foo", "a\\b", "\n"]) await lookup.send();
  name.value = "ok";
  for (tags.value of ["bad", "{}", "[{}]"]) await lookup.send();
  assert.equal(lookup.calls.length, 2);
  const simple = page({ method: "GET", environment: "preview" });
  await simple.send();
  assert.equal(simple.calls[0].options.credentials, "same-origin");
  assert.equal(page({ method: "GET", keyed: true }).elements.submit.disabled, true);
  assert.equal(page({ method: "PATCH" }).elements.submit.disabled, true);
  console.log("ok");
}
run().catch(error => { console.error(error); process.exitCode = 1; });
