/// JavaScript snippets evaluated inside the hidden WebView.
///
/// Keep these dependency-free and ES5-ish: they run in whatever Chromium
/// (Windows WebView2, Android System WebView, WKWebView) is installed on the
/// device, and must never rely on app-side helpers.
library;

/// Polled while waiting for a Cloudflare challenge to clear and the page to be
/// usable. Returns a JSON string; every field is optional on the Dart side.
const String hiddenWebViewProbeJs = r'''
(function () {
  try {
    var cfIframe = document.querySelector(
        'iframe[src*="cf_chl"], iframe[src*="challenges.cloudflare.com"]');
    var cfMarker = document.querySelector(
        '#challenge-form, #cf-challenge-running, #cf-please-wait, #cf-challenge-stage');
    var hdButtons = document.querySelectorAll('button.hd_btn');
    return JSON.stringify({
      t: (document.title || '').slice(0, 300),
      u: location.href,
      r: document.readyState === 'complete',
      c: !!cfIframe || !!cfMarker,
      h: hdButtons.length,
      n: window.__hwv_nav_token || ''
    });
  } catch (e) {
    return JSON.stringify({ t: '', u: location.href, r: false, c: false, h: 0, n: '' });
  }
})()
''';

/// Dismisses the site's promotional modals so they cannot cover the player.
///
/// Every episode page opens with a subscription dialog ("عرض اشتراك فاصل بلس")
/// whose buttons are "إغلاق" and "ربما لاحقًا". Observed live on the mirror: the
/// overlay is present on load, before any player button exists, so a headless
/// session that never dismisses it keeps the player area covered. The player
/// markup itself is not inside the dialog, but the scroll handler that loads the
/// lazy `player_iframe` is, which is exactly what the WebView path needs.
///
/// Runs defensively: it returns how many dismissals it made and never throws.
const String hiddenWebViewDismissModalsJs = r'''
(function () {
  try {
    var dismissed = 0;
    var labels = ['ربما لاحقا', 'ربما لاحقًا', 'إغلاق', 'اغلاق', 'ليس الآن', 'لا شكرا'];

    function visible(el) {
      if (!el || !el.offsetParent) return false;
      var r = el.getBoundingClientRect();
      return r.width > 4 && r.height > 4;
    }

    // Only a real overlay counts: fixed/sticky element covering a large area.
    function overlaying(el) {
      var node = el;
      for (var d = 0; node && d < 12; d++) {
        var cs = window.getComputedStyle(node);
        if (cs && (cs.position === 'fixed' || cs.position === 'absolute')) {
          var r = node.getBoundingClientRect();
          if (r.width * r.height > window.innerWidth * window.innerHeight * 0.25) {
            return true;
          }
        }
        node = node.parentElement;
      }
      return false;
    }

    var nodes = document.querySelectorAll('button, a, [role="button"]');
    for (var i = 0; i < nodes.length && dismissed < 3; i++) {
      var text = (nodes[i].textContent || '').trim();
      var aria = (nodes[i].getAttribute('aria-label') || '').trim();
      for (var j = 0; j < labels.length; j++) {
        if ((text === labels[j] || aria === labels[j]) &&
            visible(nodes[i]) && overlaying(nodes[i])) {
          try { nodes[i].click(); dismissed++; } catch (e) {}
          break;
        }
      }
    }
    return JSON.stringify({ dismissed: dismissed });
  } catch (e) {
    return JSON.stringify({ dismissed: 0 });
  }
})()
''';

/// Returns `[[label, data-url], ...]` for every `<button class="hd_btn">` in
/// the rendered DOM, preserving document order.
const String hiddenWebViewQualityButtonsJs = r'''
(function () {
  try {
    var nodes = document.querySelectorAll('button.hd_btn');
    var out = [];
    for (var i = 0; i < nodes.length; i++) {
      var label = (nodes[i].textContent || '').trim();
      var url = nodes[i].getAttribute('data-url');
      if (url) {
        out.push([label, url]);
      }
    }
    return JSON.stringify(out);
  } catch (e) {
    return JSON.stringify([]);
  }
})()
''';
