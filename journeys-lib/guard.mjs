// The walker's ONE network guard, used by the journey walk and by the scroll check: a walk never pays and never opens or
// posts to a page on another site. It refuses (1) any write (not GET/HEAD) to a payment host and (2) any navigation to a
// host that is not one of the walked sites, form posts included. It does NOT refuse a background write (fetch, XHR,
// beacon) to another host that is not a payment host, so analytics and third-party scripts behave as they do for a visitor.
export const PAYMENT_HOSTS = /(^|\.)(stripe\.com|paypal\.com|squareup\.com|braintreegateway\.com|checkout\.com|gumroad\.com)$/i;

const inFrame = (req) => { try { return !!req.frame().parentFrame(); } catch { return false; } }; // no frame yet (a popup): treated as a page

// `ctx.aborted` collects the refused urls, so walk-watch does not count our own refusal against the page.
// `measuring` (the scroll check, which looks at a page as a visitor sees it): an embed inside the page (a video, a map, a
// human check) may still be read from its own host, and a refused navigation leaves the page where it is.
export async function guardContext(context, { allowedHosts, ctx, measuring = false, onBlocked }) {
  await context.route("**/*", (route) => {
    const req = route.request();
    let u; try { u = new URL(req.url()); } catch { return route.fallback(); }
    const write = req.method() !== "GET" && req.method() !== "HEAD";
    const refuse = (kind, code) => { ctx.aborted.add(req.url()); onBlocked?.({ kind, method: req.method(), url: u }); return route.abort(code); };
    if (write && PAYMENT_HOSTS.test(u.hostname)) return refuse("payment");
    if (req.isNavigationRequest() && !allowedHosts.has(u.host) && u.protocol.startsWith("http") && !(measuring && !write && inFrame(req))) return refuse("offsite", measuring ? "aborted" : undefined);
    return route.fallback(); // the same as continue(), except that a route registered before this one (a test's stand-in host) still gets it
  });
}
