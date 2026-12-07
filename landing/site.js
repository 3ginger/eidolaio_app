const shared = location.pathname.match(/^\/post\/([1-9][0-9]*)\/?$/);
const button = document.getElementById('reveal');
if (shared) {
  document.title = 'Shared discovery — Eidola';
  document.getElementById('heading').textContent = 'Shared discovery';
  document.querySelector('.intro p').textContent = 'Open this link on your iPhone to see the original discovery.';
  const link = document.getElementById('shared');
  link.href = 'io.eidola.app://post/' + shared[1];
  link.hidden = false;
} else {
  const ctx = document.querySelector('canvas').getContext('2d');
  if (ctx) {
    ctx.strokeStyle = '#fff6ce';
    ctx.lineWidth = 4;
    ctx.lineCap = 'round';
    ctx.shadowColor = '#422e25';
    ctx.shadowBlur = 3;
    ctx.beginPath();
    ctx.ellipse(205, 120, 50, 52, -0.03, 0, 2 * Math.PI);
    ctx.moveTo(448, 119);
    ctx.ellipse(397, 119, 51, 53, 0, 0, 2 * Math.PI);
    ctx.moveTo(172, 258);
    ctx.bezierCurveTo(214, 349, 368, 352, 427, 255);
    ctx.stroke();
    button.hidden = false;
    button.addEventListener('click', () => {
      const shown = document.getElementById('scene').classList.toggle('traced');
      button.setAttribute('aria-pressed', String(shown));
      button.firstChild.textContent = shown ? 'View original ' : 'Reveal the face ';
    });
  }
}
