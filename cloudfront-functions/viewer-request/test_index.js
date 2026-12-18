const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

// As cloudfront.tf does with wagtail_domain.
const source = fs
  .readFileSync(path.join(__dirname, "index.js"), "utf8")
  .replaceAll("__WAGTAIL_DOMAIN__", "example.com");

const handler = vm.runInNewContext(`${source}\nhandler;`);

function eventFor({
  host = "www.example.com",
  uri = "/help",
  querystring = {},
} = {}) {
  return {
    request: {
      uri,
      querystring,
      headers: {
        host: {
          value: host,
        },
      },
    },
  };
}

test("returns the original request when the host is already apex", () => {
  const event = eventFor({ host: "example.com" });

  assert.equal(handler(event), event.request);
});

test("matches the apex host case-insensitively and ignores a port", () => {
  const event = eventFor({ host: "Example.COM:443" });

  assert.equal(handler(event), event.request);
});

test("redirects www hosts to apex", () => {
  const response = handler(
    eventFor({ host: "www.example.com", uri: "/about" }),
  );

  assert.equal(response.statusCode, 301);
  assert.equal(response.statusDescription, "Moved Permanently");
  assert.equal(response.headers.location.value, "https://example.com/about");
});

test("redirects any other host to apex", () => {
  const otherHosts = [
    "d111111abcdef8.cloudfront.net",
    "www.example.org",
    "example.com.evil.test",
    "",
  ];

  for (const host of otherHosts) {
    const event = eventFor({ host, uri: "/static/css/site.css" });
    if (host === "") {
      delete event.request.headers.host;
    }

    const response = handler(event);

    assert.equal(response.statusCode, 301, host);
    assert.equal(
      response.headers.location.value,
      "https://example.com/static/css/site.css",
      host,
    );
  }
});

test("blocks known bad paths", () => {
  const badPaths = [
    "/.env",
    "/wp-login.php",
    "/.git/config",
    "/ADMIN.PHP?debug=true#section",
  ];

  for (const uri of badPaths) {
    const response = handler(eventFor({ host: "example.com", uri }));

    assert.equal(response.statusCode, 403, uri);
    assert.equal(response.statusDescription, "Forbidden", uri);
    assert.equal(response.body, "Access denied", uri);
  }
});

test("blocks percent-encoded known bad paths", () => {
  const encodedBadPaths = [
    "/%2Eenv",
    "/%2egit/config",
    "/.%67it/config",
    "/.%45NV",
    "/index%2Ephp",
    "/wp%2Dadmin/",
    "/%77p-login.php",
  ];

  for (const uri of encodedBadPaths) {
    const response = handler(eventFor({ host: "example.com", uri }));

    assert.equal(response.statusCode, 403, uri);
  }
});

test("passes through paths with other or malformed percent-encoding", () => {
  const uris = ["/caf%C3%A9/", "/100%25/", "/bad%zz/", "/trailing%", "/%ff/"];

  for (const uri of uris) {
    const event = eventFor({ host: "example.com", uri });

    assert.equal(handler(event), event.request, uri);
  }
});

test("redirects the security.txt well-known URIs", () => {
  const securityTxtUris = [
    "/security.txt",
    "/.well-known/security.txt",
    "/.well_known/security.txt",
    "/SECURITY.TXT?utm=1#frag",
  ];

  for (const uri of securityTxtUris) {
    const response = handler(eventFor({ host: "example.com", uri }));

    assert.equal(response.statusCode, 302, uri);
    assert.equal(
      response.headers.location.value,
      "https://vulnerability-reporting.service.security.gov.uk/.well-known/security.txt",
      uri,
    );
  }
});

test("does not redirect ordinary paths that merely start with security", () => {
  const contentUris = [
    "/security-architect/",
    "/security-architect/skills/",
    "/security-operations/",
    "/securitytxt-guidance/",
    "/xwell-known/security.txt",
    // Only the two canonical files are the security.txt: a bare /security
    // or /.well-known/security is a page like any other.
    "/security",
    "/security/",
    "/.well-known/security",
  ];

  for (const uri of contentUris) {
    const event = eventFor({ host: "example.com", uri });

    assert.equal(handler(event), event.request, uri);
  }
});
