const one = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const reduced = matchMedia('(prefers-reduced-motion: reduce)');

// The wave and the demonstration have no access to the visitor's microphone.
function drawWave(track, hero) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 1200 400');
  svg.setAttribute('preserveAspectRatio', 'none');
  for (let x = 0; x < 1200; x += 16) {
    const y = hero ? 220 - 65 * Math.cos((x-89)/79) : 184 + 60 * Math.cos(x/90);
    const h = (hero ? 36 : 74) - 15*Math.cos(x/31) + 10*Math.sin(x/47);
    const path = document.createElementNS(ns,'path');
    path.setAttribute('d', 'M' + x + ' ' + (y-h) + 'v' + (2*h));
    path.setAttribute('stroke-width', hero ? 8 : 6);
    path.style.animationDelay = (-x%620) + 'ms';
    svg.append(path);
  }
  track.append(svg);
}
all('.track').forEach((el,i) => drawWave(el, i===0));

const hold = one('.hold');
hold.onclick = () => {
  const paused = one('.visual').classList.toggle('paused');
  hold.setAttribute('aria-pressed', String(paused));
  hold.setAttribute('aria-label', paused ? 'Продолжить пример' : 'Поставить пример на паузу');
  one('.hint-bar span').textContent = paused ? 'Пауза' : 'Подсказки';
  one('.hold use').setAttribute('href', paused ? '#play' : '#pause');
  if (!paused && !reduced.matches) {
    one('.hint strong').animate([{clipPath:'inset(0 100% 0 0)'},{clipPath:'inset(0)'}],{duration:1650,easing:'steps(42)'});
    all('.visual .track path').forEach(p => p.getAnimations().forEach(a => { a.currentTime = 0; a.play(); }));
  } else {
    one('.hint strong').getAnimations().forEach(a => a.cancel());
  }
};

const menu = one('.menu');
const header = one('header');
function toggleMenu(show) {
  header.classList.toggle('open',show);
  menu.setAttribute('aria-expanded',String(show));
  one('.menu path').setAttribute('d',show?'M4 4l16 16M4 20 20 4':'M2 7h20M2 17h20');
}
menu.onclick = () => toggleMenu(!header.classList.contains('open'));
document.addEventListener('click', e => { if (!menu.contains(e.target)) toggleMenu(false); });
document.addEventListener('keydown', e => {
  if (e.key==='Escape' && header.classList.contains('open')) { toggleMenu(false); menu.focus(); }
});
header.addEventListener('focusout', e=> { if (e.relatedTarget && !header.contains(e.relatedTarget)) toggleMenu(false); });

// Open full-size captures in a new tab so readers on a phone can pinch to zoom.
for(const image of all('.stage img, .step img:not(figure img)')) {
  const link=document.createElement('a');
  link.href=image.src;
  link.target='_blank';
  link.rel='noopener';
  link.className='capture';
  link.setAttribute('aria-label','Открыть в полном размере. '+image.alt);
  image.replaceWith(link);
  link.append(image);
}
const features = all('.features button');
function selectFeature(active) {
  for (const button of features) {
    button.setAttribute('aria-expanded',String(button===active));
    document.getElementById(button.getAttribute('aria-controls')).hidden = button!==active;
  }
}
features.forEach(button => button.onclick = () => {
  const open = button.getAttribute('aria-expanded')==='true';
  selectFeature(open ? null : button);
  one('.features').classList.toggle('folded',open);
  if (!open && matchMedia('(max-width:850px)').matches) {
    button.parentElement.scrollIntoView({block:'start'});
  }
});
selectFeature(features[0]);

const steps = all('.step');
const tabs = all('.tabs a');
function showStep(id,scroll) {
  const active = steps.find(step=>step.id===id) || steps[0];
  for (const step of steps) step.hidden = step !== active;
  for (const tab of tabs) {
    if (tab.hash==='#'+active.id) tab.setAttribute('aria-current','step');
    else tab.removeAttribute('aria-current');
  }
  if (scroll) one('#setup').scrollIntoView();
}
function navigate(id, scroll) {
  if (steps.some(step=>step.id===id) || id==='setup') showStep(id,scroll);
  else if (id==='data') {
    one('#data').open=true;
    if (scroll) one('#data').scrollIntoView();
  } else if (scroll && id) document.getElementById(id)?.scrollIntoView();
}
document.documentElement.classList.add('enhanced');
showStep(location.hash.slice(1),false);
if(location.hash) requestAnimationFrame(()=>navigate(location.hash.slice(1),true));
window.addEventListener('hashchange',()=>navigate(location.hash.slice(1),true));
all('.tabs a,.requirement,.next[href^="#"],#nav a[href="#setup"]').forEach(a => a.addEventListener('click',e=>{
  if (e.metaKey||e.ctrlKey||e.shiftKey||e.altKey) return;
  e.preventDefault();
  if (location.hash!==a.hash) history.pushState(null,'',a.hash);
  navigate(a.hash.slice(1),true);
  if(!a.closest('.tabs')) one('.tabs [aria-current]').focus({preventScroll:true});
}));

one('.copy').onclick = async function () {
  try {
    await navigator.clipboard.writeText('codex login');
    this.textContent='Скопировано';
  } catch {
    const range=document.createRange();
    range.selectNodeContents(one('.terminal code'));
    window.getSelection().removeAllRanges();
    window.getSelection().addRange(range);
    this.textContent='⌘C';
  }
  setTimeout(()=>this.textContent='Копировать',2000);
};

const movie = one('#movie');
const video = one('#movie video');
one('[data-video]').onclick = e => {
  if (!movie.showModal || e.metaKey || e.ctrlKey || e.shiftKey) return;
  e.preventDefault();
  movie.showModal();
  if (!video.src) video.src=e.currentTarget.href;
  video.play().catch(()=>{ /* Native controls allow manual playback. */ });
};
one('#movie button').onclick = () => movie.close();
movie.addEventListener('close',()=>video.pause());
movie.addEventListener('click',e=>{ if(e.target===movie) movie.close(); });
video.addEventListener('error',()=>one('#movie p').hidden=false);

// Static links work without JavaScript and survive a release feed outage.
async function updateReleases() {
  const response = await fetch('/api/releases');
  if(!response.ok) return;
  const versions = await response.json();
  const recent = all('.releases time').map(time=>time.previousElementSibling.textContent);
  const github = 'https://github.com/vvvivaldy/sufler-macos/releases';
  for(const entry of versions.reverse()) {
    const v = entry.version;
    if(!/^\d+\.\d+\.\d+$/.test(v) || recent.includes(v) || v.localeCompare(recent[0],'en',{numeric:true})<=0) continue;
    const url = github + '/download/v'+v+'/Sufler-'+v+'.dmg';
    const row = one('.releases article').cloneNode(true);
    const link = row.querySelector('div a');
    link.textContent = v;
    link.href = github + '/tag/v'+v;
    const time = row.querySelector('time');
    time.dateTime = entry.date;
    time.textContent = new Date(entry.date).toLocaleDateString('ru-RU',{timeZone:'UTC',day:'numeric',month:'short',year:'numeric'});
    row.querySelector('h3').textContent = entry.title;
    row.querySelector('p').textContent = 'Описание изменений на GitHub доступно по номеру версии.';
    row.lastElementChild.href = url;
    row.lastElementChild.setAttribute('aria-label','Скачать версию '+v+' для Mac');
    one('.releases').prepend(row);
    all('[data-download]').forEach(a=>a.href=url);
    one('[data-checksum]').href = url + '.sha256';
    one('[data-version]').textContent = 'v'+v;
    one('[data-release]').textContent = v;
  }
}
if(location.protocol==='https:') updateReleases().catch(()=>{});
