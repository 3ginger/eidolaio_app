const shared = location.pathname.match(/^\/post\/([1-9][0-9]*)\/?$/);
if (shared) {
  document.title = 'Shared discovery — Eidola';
  document.getElementById('heading').textContent = 'Shared discovery';
  document.querySelector('.intro p').textContent = 'Open this link on your iPhone to see the original discovery.';
  const link = document.getElementById('shared');
  link.href = 'io.eidola.app://post/' + shared[1];
  link.hidden = false;
  document.getElementById('stories').hidden = true;
} else {
  enableTracing('reveal', '#scene', drawDay);
  enableTracing('night-reveal', '.night-art', drawNight);
}

function enableTracing(buttonID, sceneSelector, draw) {
  const scene = document.querySelector(sceneSelector);
  const ctx = scene.querySelector('canvas').getContext('2d');
  if (!ctx) return;

  ctx.strokeStyle = '#fff6ce';
  ctx.lineWidth = 4;
  ctx.lineCap = 'round';
  ctx.shadowColor = '#422e25';
  ctx.shadowBlur = 3;
  ctx.beginPath();
  draw(ctx);
  ctx.stroke();

  const button = document.getElementById(buttonID);
  const label = button.firstChild;
  const originalLabel = label.textContent;
  button.hidden = false;
  button.addEventListener('click', () => {
    const shown = scene.classList.toggle('traced');
    button.setAttribute('aria-pressed', String(shown));
    label.textContent = shown ? 'View original ' : originalLabel;
  });
}

function drawDay(ctx) {
  ctx.ellipse(205, 120, 50, 52, -0.03, 0, 2 * Math.PI);
  ctx.moveTo(448, 119);
  ctx.ellipse(397, 119, 51, 53, 0, 0, 2 * Math.PI);
  ctx.moveTo(172, 258);
  ctx.bezierCurveTo(214, 349, 368, 352, 427, 255);
}

function drawNight(ctx) {
  // The lintels and awning suggest raised brows and a surprised mouth.
  ctx.moveTo(364, 109);
  ctx.quadraticCurveTo(387, 91, 427, 104);
  ctx.moveTo(475, 104);
  ctx.quadraticCurveTo(509, 90, 542, 111);
  ctx.moveTo(375, 255);
  ctx.bezierCurveTo(401, 290, 481, 298, 513, 255);
  ctx.quadraticCurveTo(446, 268, 375, 255);
}
