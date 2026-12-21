// Takes the "ASKODOX తెరుస్తోంది…" cover away once Flutter has drawn its first frame (and after 20 s at most).
(function () {
  function hide() {
    var cover = document.getElementById('askodox-loading');
    if (cover && cover.parentNode) cover.parentNode.removeChild(cover);
  }
  window.addEventListener('flutter-first-frame', hide);
  setTimeout(hide, 20000);
})();
