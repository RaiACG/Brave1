(function () {
  if (window.__bfr) return;
  var state = { hideReport: false, boost: false, crisp: false };
  var style = document.createElement('style');
  function render() {
    var css = '[data-bfr-hide-report="on"] [data-bfr-report]{display:none !important}';
    if (state.boost) css += 'html{filter:saturate(1.25) contrast(1.08) brightness(1.03)}';
    if (state.crisp) css += 'img,canvas{image-rendering:pixelated !important}';
    style.textContent = css;
    if (!style.isConnected) document.documentElement.appendChild(style);
    document.documentElement.setAttribute('data-bfr-hide-report', state.hideReport ? 'on' : 'off');
  }
  function mark() {
    if (!document.body) return;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    var node;
    while ((node = walker.nextNode())) {
      if (!/report an issue/i.test(node.nodeValue)) continue;
      var el = node.parentElement;
      var target = el.closest('button, a, [role="button"]') || el.parentElement;
      if (target && target !== document.body && target.textContent.trim().length < 80) {
        target.setAttribute('data-bfr-report', '');
      }
    }
  }
  var queued = false;
  new MutationObserver(function () {
    if (queued) return;
    queued = true;
    setTimeout(function () { queued = false; mark(); }, 250);
  }).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
  window.__bfr = function (next) { Object.assign(state, next); render(); mark(); };
  render();
})();
