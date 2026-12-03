(function () {
  var b = document.getElementById('wr-bar');
  if (!b) { return 'no-bar'; }
  var names = Array.prototype.map.call(b.querySelectorAll('button'), function (x) { return x.getAttribute('data-a'); });
  var q1 = document.querySelectorAll('[data-a=cat]').length;
  var q2 = document.querySelectorAll('[data-a="cat"]').length;
  var btn = b.querySelectorAll('button')[1];
  if (btn && !document.querySelector('[data-a="cat"]')) { btn.click(); }
  var c = document.getElementById('wr-cat');
  var cr = c ? c.getBoundingClientRect() : null;
  return 'bars=' + document.querySelectorAll('#wr-bar').length +
    ' names=' + names.join(',') +
    ' q1=' + q1 + ' q2=' + q2 +
    ' cat=' + (c ? (c.className + ' ' + Math.round(cr.width) + 'x' + Math.round(cr.height) + ' rows=' + c.querySelectorAll('.list button').length + ' bg=' + getComputedStyle(c).backgroundColor) : 'none') +
    ' bodyBg=' + getComputedStyle(document.body).backgroundColor;
})()
