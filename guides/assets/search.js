// The guides' search (ADR 0110). The generator writes the text it searches to
// search-index.js. That is a plain script and not JSON, because a page opened
// from a local folder cannot fetch a file.
(() => {
  const box = document.querySelector(".search");
  const input = box.querySelector("input");
  const count = box.querySelector(".count");
  const hits = box.querySelector(".hits");
  const most = 20;
  let entries = null;
  let loading = false;
  let failed = false;

  // Lower case, with straight quotes: what a reader types. Each character
  // stays in its place, so a match's position is right in the text shown.
  const plain = (text) =>
    Array.from(text, (character) => {
      const lower = character.toLowerCase();
      return lower.length === character.length ? lower : character;
    })
      .join("")
      .replace(/[\u2018\u2019]/g, "'")
      .replace(/[\u201c\u201d]/g, '"');

  // Loaded when the reader first uses the search, not with the page.
  function load() {
    if (loading) return;
    loading = true;
    const script = document.createElement("script");
    script.src = "search-index.js";
    script.onload = () => {
      entries = window.guidesSearchIndex.map((entry) => {
        const heading = entry.section ?? entry.guide;
        return {
          ...entry,
          heading,
          plainHeading: plain(heading),
          plainText: plain([heading, ...entry.lines].join("\n")),
        };
      });
      search();
    };
    script.onerror = () => {
      failed = true;
      search();
    };
    document.head.append(script);
  }

  // Sections that have every word. Those with the words in their heading come
  // first, then those with the words together, then the rest.
  function matches(query, words) {
    const rank = (entry) =>
      words.every((word) => entry.plainHeading.includes(word)) ? 0 : entry.plainText.includes(query) ? 1 : 2;
    return entries
      .filter((entry) => words.every((word) => entry.plainText.includes(word)))
      .map((entry) => ({ entry, rank: rank(entry) }))
      .sort((a, b) => a.rank - b.rank)
      .map(({ entry }) => entry);
  }

  // The line that has the most of the words, cut to what fits.
  function excerpt(entry, query, words) {
    const score = (line) => {
      const text = plain(line);
      return words.filter((word) => text.includes(word)).length + (text.includes(query) ? 1 : 0);
    };
    let best = entry.lines[0] ?? "";
    for (const line of entry.lines) if (score(line) > score(best)) best = line;
    const places = words.map((word) => plain(best).indexOf(word)).filter((place) => place >= 0);
    const start = Math.max(0, Math.min(...places, best.length) - 50);
    if (best.length <= 140 || !places.length) return best.length <= 140 ? best : best.slice(0, 140) + "…";
    return (start ? "…" : "") + best.slice(start, start + 140) + (start + 140 < best.length ? "…" : "");
  }

  // Adds text to an element, with the words marked. Never as HTML.
  function mark(element, text, words) {
    const escaped = words.map((word) => word.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
    const pattern = new RegExp(escaped.sort((a, b) => b.length - a.length).join("|"), "g");
    let end = 0;
    for (const match of plain(text).matchAll(pattern)) {
      const found = document.createElement("mark");
      found.textContent = text.slice(match.index, match.index + match[0].length);
      element.append(text.slice(end, match.index), found);
      end = match.index + match[0].length;
    }
    element.append(text.slice(end));
  }

  function note(text) {
    const paragraph = document.createElement("p");
    paragraph.textContent = text;
    return paragraph;
  }

  function search() {
    const query = plain(input.value).trim().replace(/\s+/g, " ");
    hits.replaceChildren();
    hits.hidden = !query || !(entries || failed);
    count.textContent = "";
    if (hits.hidden) return;
    if (failed) {
      count.textContent = "The search could not load.";
      return hits.append(note(count.textContent));
    }
    const words = query.split(" ");
    const found = matches(query, words);
    count.textContent = found.length === 1 ? "1 section" : `${found.length} sections`;
    if (!found.length) return hits.append(note("No section has all of these words."));
    const list = document.createElement("ol");
    for (const entry of found.slice(0, most)) {
      const link = document.createElement("a");
      link.href = entry.url;
      const heading = document.createElement("strong");
      mark(heading, entry.heading, words);
      link.append(heading);
      if (entry.section) {
        const guide = document.createElement("span");
        guide.textContent = ` in ${entry.guide}`;
        link.append(guide);
      }
      link.append(document.createElement("br"));
      mark(link, excerpt(entry, query, words), words);
      const item = document.createElement("li");
      item.append(link);
      list.append(item);
    }
    hits.append(list);
    if (found.length > most) hits.append(note(`The first ${most} of ${found.length}. Add a word to see fewer.`));
  }

  input.addEventListener("focus", () => {
    load();
    search();
  });
  input.addEventListener("input", () => {
    load();
    search();
  });
  box.addEventListener("keydown", (event) => {
    const links = [...hits.querySelectorAll("a")];
    const place = links.indexOf(document.activeElement);
    if (event.key === "Escape") {
      input.focus();
      hits.hidden = true;
    } else if (event.key === "Enter" && document.activeElement === input && !hits.hidden) {
      links[0]?.click();
    } else if (event.key === "ArrowDown" && !hits.hidden) {
      event.preventDefault();
      links[Math.min(place + 1, links.length - 1)]?.focus();
    } else if (event.key === "ArrowUp" && place >= 0) {
      event.preventDefault();
      (links[place - 1] ?? input).focus();
    }
  });
  // A result can be a section of this page, which stays open.
  hits.addEventListener("click", (event) => {
    if (event.target.closest("a")) hits.hidden = true;
  });
  document.addEventListener("pointerdown", (event) => {
    if (!box.contains(event.target)) hits.hidden = true;
  });
  box.addEventListener("focusout", (event) => {
    if (event.relatedTarget && !box.contains(event.relatedTarget)) hits.hidden = true;
  });

  box.hidden = false;
})();
