// Local simulation. The two Chrome scenes reuse one working cart.
const demo = document.querySelector('#demo');
const play = demo.querySelector('#play');
const steps = [...demo.querySelectorAll('[data-step]')];
const panes = [...demo.querySelectorAll('.pane')];
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
const cart = demo.querySelector('#cart');
const less = cart.querySelector('#less');
const more = cart.querySelector('#more');
const shipping = cart.querySelector('#shipping');
const durations = [4200, 4200, 5200, 4200, 0];
let active = 0;
let quantity = 1;
let elapsed = 0;
let start;
let frame;

function money(amount) {
  return '¥' + (Number.isInteger(amount) ? amount : amount.toFixed(2));
}

function setQuantity(count) {
  quantity = count;
  const subtotal = quantity * 49.5;
  const fixed = active === 3;
  const fee = fixed ? (subtotal >= 99 ? 0 : 8) : (subtotal > 99 ? 0 : 8);
  cart.querySelector('#count').value = quantity;
  cart.querySelector('#subtotal').textContent = money(subtotal);
  shipping.textContent = fee ? money(fee) : shipping.dataset.free;
  shipping.classList.toggle('error', subtotal === 99 && fee > 0);
  shipping.classList.toggle('free', fee === 0);
  cart.querySelector('#total').textContent = money(subtotal + fee);
  less.disabled = quantity <= 1;
  more.disabled = quantity >= 9;
}

// The pointer and the amount change share the same playback clock.
function tick(now) {
  elapsed = now - start;
  if (elapsed >= durations[active]) {
    show(active + 1, true);
    return;
  }
  if (!cart.hidden && elapsed >= 1450 && quantity === 1) setQuantity(2);
  frame = requestAnimationFrame(tick);
}

function playback(playing) {
  cancelAnimationFrame(frame);
  const last = active === steps.length - 1;
  const running = playing && !last;
  demo.classList.toggle('paused', !playing);
  if (playing) demo.classList.add('running');
  play.classList.toggle('playing', running);
  play.textContent = last ? play.dataset.replay : running ? play.dataset.pause : play.dataset.play;
  if (!running) return;
  start = performance.now() - elapsed;
  frame = requestAnimationFrame(tick);
}

function show(index, playing) {
  active = index;
  elapsed = 0;
  demo.style.setProperty('--duration', durations[index] + 'ms');
  demo.classList.remove('running');
  const target = steps[index].getAttribute('aria-controls');
  steps.forEach((button, i) => button.setAttribute('aria-pressed', String(i === index)));
  panes.forEach(pane => { pane.hidden = pane.id !== target; });
  if (!cart.hidden) {
    cart.querySelector('#cart-step').textContent = '0' + (index + 1) + ' / 05';
    setQuantity(playing ? 1 : 2);
  }
  playback(playing);
}

// Trying the quantity control stops the story. Play restages the original case.
function explore(delta) {
  playback(false);
  demo.classList.remove('running');
  setQuantity(quantity + delta);
}
less.addEventListener('click', () => explore(-1));
more.addEventListener('click', () => explore(1));
steps.forEach((button, i) => button.addEventListener('click', () => show(i, false)));
play.hidden = false;
play.addEventListener('click', () => {
  if (play.classList.contains('playing')) playback(false);
  else if (active === steps.length - 1) show(0, true);
  else if (!demo.classList.contains('running')) show(active, true);
  else playback(true);
});

const trigger = document.querySelector('.secondary');
function openDemo() {
  if (location.hash !== '#demo' || demo.open) return;
  demo.showModal();
  show(0, !reducedMotion.matches);
}
trigger.href = '#demo';
document.querySelector('#close').addEventListener('click', () => demo.close());
demo.addEventListener('close', () => {
  cancelAnimationFrame(frame);
  if (location.hash === '#demo') history.replaceState(null, '', location.pathname + location.search);
  trigger.focus({preventScroll: true});
});
window.addEventListener('hashchange', () => {
  if (location.hash === '#demo') openDemo();
  else if (demo.open) demo.close();
});
openDemo();

const copy = document.querySelector('#copy');
const original = copy.textContent;
let reset;
copy.hidden = false;
copy.setAttribute('aria-live', 'polite');
copy.addEventListener('click', async () => {
  const prompt = document.querySelector('#prompt');
  try {
    await navigator.clipboard.writeText(prompt.textContent);
    copy.textContent = copy.dataset.ok;
  } catch {
    const range = document.createRange();
    range.selectNodeContents(prompt);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    copy.textContent = copy.dataset.manual;
  }
  clearTimeout(reset);
  reset = setTimeout(() => { copy.textContent = original; }, 3000);
});

// Decorative light trails. Redraw only on layout changes.
const canvas=document.querySelector('canvas');
function paint(){
 const w=canvas.clientWidth,h=canvas.clientHeight;
 const rect=document.querySelector('.tile').getBoundingClientRect();
 const bounds=canvas.getBoundingClientRect();
 const x=rect.x-bounds.x+rect.width/2, y=rect.y-bounds.y+rect.height/2;
 const scale=Math.min(w<=760?w/750:w/1400,h/680);
 const ctx=canvas.getContext('2d');
 if(!ctx)return;
 const ratio=Math.min(2,devicePixelRatio,3200/w);
 canvas.width=w*ratio;canvas.height=h*ratio;ctx.scale(ratio,ratio);ctx.translate(x,y);ctx.scale(scale,scale);
 const tau=2*Math.PI;
 let seed=965;const random=()=>((seed=seed*16807%2147483647)/2147483647);

  for(let n=0;n<540;n++){
    const px=random()*1530-1080,py=random()*920-460;
    ctx.fillStyle='rgba(190,226,255,'+random()*.68+')';
    ctx.beginPath();ctx.arc(px,py,random()*.97,0,tau);ctx.fill()
  }
  ctx.rotate(-.51);
  ctx.globalCompositeOperation='lighter';
  const glow=ctx.createRadialGradient(0,0,50,0,0,400);
  glow.addColorStop(0,'#2d5af868');glow.addColorStop(.5,'#07257235');glow.addColorStop(1,'#00000000')
  ctx.fillStyle=glow;ctx.fillRect(-420,-420,840,840);
  for(let n=0;n<270;n++){
    const s=n/270,angle=(s-.45)*.48,rx=296+64*s,ry=100+75*Math.sin(2.4*s);
    ctx.beginPath();ctx.ellipse(0,0,rx,ry,angle,0,tau);
    const grad=ctx.createLinearGradient(-330,-120,310,170);
    for(const [i,color] of [[0,'#5e3bba'],[.32,'#1173ef'],[.52,'#112874'],[.7,'#07caff'],[1,'#607fff']])grad.addColorStop(i,color);
    ctx.strokeStyle=grad;ctx.lineWidth=random()*.9+.26;ctx.globalAlpha=.05+random()*.14;
    ctx.stroke()
  }
  ctx.globalAlpha=1;
  for(const [n,ang] of [[.15,3.8],[.82,.15],[.5,2.28]]){
    const rx=296+64*n,ry=100+75*Math.sin(2.4*n);
    ctx.save();ctx.rotate((n-.45)*.48);
    ctx.translate(rx*Math.cos(ang),ry*Math.sin(ang));
    const grad=ctx.createRadialGradient(0,0,0,0,0,32);
    grad.addColorStop(0,'#ffffff');grad.addColorStop(.09,'#9cefff');grad.addColorStop(.28,'#159dff84');grad.addColorStop(1,'#034baa00');
    ctx.fillStyle=grad;ctx.fillRect(-36,-36,72,72);ctx.restore()
  }
}
new ResizeObserver(paint).observe(document.querySelector('.stage'));
