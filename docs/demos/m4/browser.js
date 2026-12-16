// The M4 demo's browser probe (cumulus #404). Two snippets, pasted into the
// page's console (or run by a browser tool) around each action:
//
//   ARM    before the action: sets window.__marker = Math.random(), keeps a
//          copy in sessionStorage (which a page load would not erase), and
//          starts recording every fetch the page makes with the answer's
//          status and Content-Type.
//   CHECK  after the action: compares window.__marker with the copy, counts
//          the document's navigation entries, and lists the fetches since
//          ARM. A full page load would leave window.__marker undefined, add
//          no fetch, and reset the navigation entry.
//
// Turbo calls the global `fetch` at request time, so the wrapper sees its
// requests. The network panel (or the browser tool's network log) is read as
// a second, independent record.

// ---- ARM
(() => {
  window.__marker = Math.random();
  sessionStorage.setItem("m4-marker", String(window.__marker));
  sessionStorage.setItem("m4-url", location.href);
  window.__m4fetches = [];
  if (!window.__m4wrapped) {
    const original = window.fetch;
    window.fetch = async (input, init) => {
      const response = await original(input, init);
      const url = typeof input === "string" ? input : input.url;
      const method = (init && init.method) || (input && input.method) || "GET";
      window.__m4fetches.push({
        method, url: new URL(url, location.href).pathname, status: response.status,
        contentType: response.headers.get("content-type"),
        accept: init && init.headers ? new Headers(init.headers).get("accept") : null
      });
      return response;
    };
    window.__m4wrapped = true;
  }
  performance.clearResourceTimings();
  return { marker: window.__marker, url: location.pathname,
           navigationEntries: performance.getEntriesByType("navigation").length };
})();

// ---- CHECK
(() => {
  const kept = sessionStorage.getItem("m4-marker");
  const nav = performance.getEntriesByType("navigation");
  return {
    marker: window.__marker === undefined ? "undefined (the page was reloaded)" : window.__marker,
    markerKept: window.__marker !== undefined && String(window.__marker) === kept,
    urlBefore: new URL(sessionStorage.getItem("m4-url")).pathname,
    urlNow: location.pathname,
    navigationEntries: nav.length,
    navigationType: nav.length ? nav[0].type : null,
    fetches: window.__m4fetches || [],
    resourceFetches: performance.getEntriesByType("resource")
      .filter((e) => e.initiatorType === "fetch" || e.initiatorType === "xmlhttprequest")
      .map((e) => new URL(e.name).pathname)
  };
})();
