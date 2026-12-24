// Reads a page or a sitemap and answers CSS selectors: parse5 (the HTML standard parser), htmlparser2 (XML) and css-select,
// the same libraries cheerio is built on. 24 Dec 2026, Dependabot alerts 1-10: cheerio 1.2.0 is its newest release and still
// needs domutils 3, css-what 6 and parse5 7; the fixes are only in domutils 4, css-what 8 and parse5 8, and forcing them under
// cheerio with an override breaks every page read ("adapter.isTag is not a function"). Go back to cheerio only once it ships on them.
import { parse } from 'parse5';
import { adapter } from 'parse5-htmlparser2-tree-adapter';
import { parseDocument } from 'htmlparser2';
import { selectAll } from 'css-select';

export { textContent } from 'domutils';

// Each returns find(selector): the matching elements in document order (attributes are in el.attribs).
export function readHtml(html) {
  const doc = parse(html, { treeAdapter: adapter });
  return (selector) => selectAll(selector, doc);
}

export function readXml(xml) {
  const doc = parseDocument(xml, { xmlMode: true });
  return (selector) => selectAll(selector, doc, { xmlMode: true });
}
