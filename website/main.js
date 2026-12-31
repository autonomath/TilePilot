// Hero demo: the same five windows under four TilePilot layout actions.
(() => {
  const demo = document.getElementById('demo');
  const stage = document.getElementById('stage');
  if (!demo || !stage) return;

  const pill = document.getElementById('demo-pill');
  const status = document.getElementById('demo-status');
  const buttons = Array.from(demo.querySelectorAll('.demo-actions button'));
  const wins = Object.fromEntries(Array.from(stage.querySelectorAll('.win')).map((el) => [el.dataset.win, el]));

  // [x, y, w, h, z, state] in percent of the stage.
  const layouts = {
    float: {
      pill: ['Tiling Off', false],
      status: 'Five floating windows, stacked wherever they were last dropped.',
      wins: {
        editor: [6, 9, 44, 54, 2, 'floating'],
        browser: [27, 17, 50, 60, 3, 'floating'],
        terminal: [55, 6, 36, 42, 4, 'floating'],
        notes: [12, 44, 32, 46, 5, 'floating'],
        calc: [70, 52, 17, 36, 6, 'floating'],
      },
    },
    tile: {
      pill: ['Tiling On', true],
      status: 'Four windows tiled side by side. Calculator is set to Never Auto-Tile, so it stays floating.',
      wins: {
        editor: [1.5, 2.5, 48, 95, 1, 'tiled'],
        browser: [51, 2.5, 47.5, 46.5, 1, 'tiled'],
        terminal: [51, 51, 23, 46.5, 1, 'tiled'],
        notes: [75.5, 51, 23, 46.5, 1, 'tiled'],
        calc: [60, 22, 17, 40, 6, 'floating'],
      },
    },
    grid: {
      pill: ['Tiling Off', false],
      status: 'A floating grid. The last column stretches one window instead of leaving a hole.',
      wins: {
        editor: [1.5, 2.5, 31.3, 46.5, 1, 'floating'],
        browser: [34.3, 2.5, 31.3, 46.5, 1, 'floating'],
        terminal: [67.2, 2.5, 31.3, 95, 1, 'floating'],
        notes: [1.5, 51, 31.3, 46.5, 1, 'floating'],
        calc: [34.3, 51, 31.3, 46.5, 1, 'floating'],
      },
    },
    template: {
      pill: ['Template', false],
      status: 'A saved Template: exact floating slots, with the browser always in the center.',
      wins: {
        browser: [22, 2.5, 56, 95, 1, 'floating'],
        editor: [1.5, 2.5, 19, 46.5, 1, 'floating'],
        notes: [1.5, 51, 19, 46.5, 1, 'floating'],
        terminal: [79.5, 2.5, 19, 46.5, 1, 'floating'],
        calc: [79.5, 51, 19, 46.5, 1, 'floating'],
      },
    },
  };
  const order = ['float', 'tile', 'grid', 'template'];
  let current = 'float';

  function apply(name) {
    const layout = layouts[name];
    if (!layout) return;
    current = name;
    stage.dataset.layout = name;
    for (const [key, [x, y, w, h, z, state]] of Object.entries(layout.wins)) {
      const el = wins[key];
      if (!el) continue;
      el.style.setProperty('--x', x);
      el.style.setProperty('--y', y);
      el.style.setProperty('--w', w);
      el.style.setProperty('--h', h);
      el.style.setProperty('--z', z);
      el.dataset.state = state;
    }
    pill.textContent = layout.pill[0];
    pill.classList.toggle('is-on', layout.pill[1]);
    status.textContent = layout.status;
    for (const button of buttons) {
      button.setAttribute('aria-pressed', String(button.dataset.layout === name));
    }
  }

  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  let timer = null;
  let userTookOver = false;
  let hovering = false;
  let visible = true;

  function stop() {
    if (timer) clearInterval(timer);
    timer = null;
  }
  function start() {
    if (reduceMotion || userTookOver || hovering || !visible || document.hidden || timer) return;
    timer = setInterval(() => apply(order[(order.indexOf(current) + 1) % order.length]), 3400);
  }

  for (const button of buttons) {
    button.addEventListener('click', () => {
      userTookOver = true;
      stop();
      apply(button.dataset.layout);
    });
  }
  demo.addEventListener('pointerenter', () => { hovering = true; stop(); });
  demo.addEventListener('pointerleave', () => { hovering = false; start(); });
  demo.addEventListener('focusin', () => { hovering = true; stop(); });
  demo.addEventListener('focusout', () => { hovering = false; start(); });
  document.addEventListener('visibilitychange', () => (document.hidden ? stop() : start()));
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      visible ? start() : stop();
    }, { threshold: 0.25 }).observe(demo);
  }

  apply(reduceMotion ? 'tile' : 'float');
  if (!reduceMotion) setTimeout(() => { if (!userTookOver && current === 'float') apply('tile'); start(); }, 1600);
})();

// Work Area demo: a desktop on a big TV, then inside a Work Area, then with the menu bar shown above it.
(() => {
  const demo = document.getElementById('wa-demo');
  const screen = document.getElementById('wa-screen');
  if (!demo || !screen) return;

  const status = document.getElementById('wa-status');
  const buttons = Array.from(demo.querySelectorAll('.wa-actions button'));
  const wins = Object.fromEntries(Array.from(screen.querySelectorAll('.win')).map((el) => [el.dataset.win, el]));
  const pointer = screen.querySelector('.wa-pointer');
  const mirrorBar = screen.querySelector('.mirror-bar');
  const fileItem = screen.querySelector('.mirror-file');

  // [x, y, w, h, z, state] in percent of the screen. The Work Area is x 15–85, y 24–94.
  const inside = {
    editor: [15.6, 24.8, 34.2, 68.4, 1, 'tiled'],
    browser: [50.4, 24.8, 34, 33.9, 1, 'tiled'],
    terminal: [50.4, 59.3, 34, 33.9, 1, 'tiled'],
    notes: [64, 29, 16, 26, 5, 'floating'],
  };
  const steps = {
    whole: {
      status: 'A 4K TV across the room. Tiled windows stretch to the far corners, and the menu bar sits at the very top edge.',
      wins: {
        editor: [0.6, 4.4, 49.2, 95, 1, 'tiled'],
        browser: [50.4, 4.4, 49, 47.2, 1, 'tiled'],
        terminal: [50.4, 52.2, 49, 47.2, 1, 'tiled'],
        notes: [79, 8, 18, 30, 5, 'floating'],
      },
    },
    area: {
      status: 'With a Work Area, everything stays in a comfortable rectangle. A floating window dropped outside moves back in.',
      wins: inside,
    },
    bar: {
      status: "Turn on the menu bar and the app's menus and icons sit right above your windows. Choosing an item uses the real menu.",
      wins: inside,
    },
  };
  const order = ['whole', 'area', 'bar'];
  let current = 'whole';

  function placePointer() {
    if (current === 'bar' && mirrorBar && fileItem) {
      // Offsets ignore the bar's slide-in transform, so this is where File ends up.
      const x = mirrorBar.offsetLeft + fileItem.offsetLeft + fileItem.offsetWidth * 0.6;
      const y = mirrorBar.offsetTop + fileItem.offsetTop + fileItem.offsetHeight * 0.55;
      pointer.style.left = (x / screen.clientWidth) * 100 + '%';
      pointer.style.top = (y / screen.clientHeight) * 100 + '%';
    } else {
      pointer.style.left = '';
      pointer.style.top = '';
    }
  }

  function apply(name) {
    const step = steps[name];
    if (!step) return;
    current = name;
    screen.dataset.step = name;
    for (const [key, [x, y, w, h, z, state]] of Object.entries(step.wins)) {
      const el = wins[key];
      if (!el) continue;
      el.style.setProperty('--x', x);
      el.style.setProperty('--y', y);
      el.style.setProperty('--w', w);
      el.style.setProperty('--h', h);
      el.style.setProperty('--z', z);
      el.dataset.state = state;
    }
    placePointer();
    status.textContent = step.status;
    for (const button of buttons) {
      button.setAttribute('aria-pressed', String(button.dataset.step === name));
    }
  }

  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  let timer = null;
  let userTookOver = false;
  let hovering = false;
  let visible = false;

  function stop() {
    if (timer) clearInterval(timer);
    timer = null;
  }
  function start() {
    if (reduceMotion || userTookOver || hovering || !visible || document.hidden || timer) return;
    timer = setInterval(() => apply(order[(order.indexOf(current) + 1) % order.length]), 3800);
  }

  for (const button of buttons) {
    button.addEventListener('click', () => {
      userTookOver = true;
      stop();
      apply(button.dataset.step);
    });
  }
  demo.addEventListener('pointerenter', () => { hovering = true; stop(); });
  demo.addEventListener('pointerleave', () => { hovering = false; start(); });
  demo.addEventListener('focusin', () => { hovering = true; stop(); });
  demo.addEventListener('focusout', () => { hovering = false; start(); });
  document.addEventListener('visibilitychange', () => (document.hidden ? stop() : start()));
  window.addEventListener('resize', placePointer);
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      visible ? start() : stop();
    }, { threshold: 0.35 }).observe(demo);
  } else {
    visible = true;
  }

  apply(reduceMotion ? 'bar' : 'whole');
  start();
})();

// Key window shots: switch between browsing a group and searching every group.
(() => {
  const figure = document.getElementById('builder-shot');
  if (!figure) return;
  const caption = document.getElementById('builder-caption');
  const captions = {
    browse: 'Each group lists its actions by section. The check marks what the key does now.',
    search: 'Search looks through every group at once: actions, apps, macOS controls, and your shortcuts.',
  };
  const buttons = Array.from(figure.querySelectorAll('button[data-show]'));
  const images = Array.from(figure.querySelectorAll('.zoom[data-view]'));
  for (const button of buttons) {
    button.addEventListener('click', () => {
      const view = button.dataset.show;
      for (const b of buttons) b.setAttribute('aria-pressed', String(b === button));
      for (const img of images) img.hidden = img.dataset.view !== view;
      caption.textContent = captions[view];
    });
  }
})();

// Recordings play on their own unless the visitor prefers reduced motion.
(() => {
  if (!window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  for (const video of document.querySelectorAll('video[autoplay]')) {
    video.removeAttribute('autoplay');
    video.pause();
    video.controls = true;
  }
})();

// Screenshot viewer: a click shows the full-size image over the page; a click, ×, or Esc closes it.
(() => {
  const viewer = document.getElementById('viewer');
  if (!viewer || typeof viewer.showModal !== 'function') return;
  const big = viewer.querySelector('img');
  let opener = null;
  document.addEventListener('click', (event) => {
    const button = event.target.closest('.zoom');
    if (!button) return;
    const img = button.querySelector('img');
    big.src = img.currentSrc || img.src;
    big.alt = img.alt;
    opener = button;
    viewer.showModal();
  });
  viewer.addEventListener('click', () => viewer.close());
  viewer.addEventListener('close', () => {
    big.removeAttribute('src');
    if (opener) opener.focus();
  });
})();

// Focus Modes share a stack of sample windows. Backdrop changes only the cover's depth.
(() => {
  const demo = document.querySelector('.focus-demo');
  if (!demo) return;
  const screen = demo.querySelector('.focus-screen');
  const stage = demo.querySelector('.focus-stage');
  const cover = demo.querySelector('.focus-cover');
  const controls = demo.querySelector('.focus-controls');
  const caption = demo.querySelector('figcaption');
  const counter = demo.querySelector('#focus-count');
  const modes = demo.querySelectorAll('.focus-switch button');
  const steps = controls.querySelectorAll('[data-step]');
  // Front to back, using the same sample apps as the layout demo.
  const windows = [
    ['browser', 9, 17, 45, 60],
    ['notes', 57, 8, 30, 33],
    ['terminal', 57, 45, 36, 34],
    ['editor', 3, 5, 47, 87],
    ['calc', 76, 25, 21, 46],
  ];
  for (const [index, [name, x, y, w, h]] of windows.entries()) {
    const sample = document.querySelector('#stage [data-win="' + name + '"]');
    if (!sample) return;
    const win = sample.cloneNode(true);
    win.dataset.state = 'floating';
    const z = (windows.length - index) * 2;
    for (const [key, value] of Object.entries({ x, y, w, h, z })) win.style.setProperty('--' + key, value);
    stage.append(win);
  }

  let count = 3;
  function show(mode, depth = 1) {
    count = depth;
    screen.dataset.mode = mode;
    for (const button of modes) button.setAttribute('aria-pressed', String(button.dataset.mode === mode));
    cover.hidden = mode === 'desktop';
    cover.style.zIndex = (windows.length - count) * 2 + 1;
    controls.hidden = mode !== 'backdrop';
    counter.textContent = count === 1 ? '1 window' : count + ' windows';
    for (const button of steps) {
      const next = count + Number(button.dataset.step);
      button.disabled = next < 1 || next > windows.length;
    }
    if (mode === 'solo') {
      caption.textContent = 'Browser is centered at its original size. Click the background or press Esc to return.';
    } else if (mode === 'desktop') {
      caption.textContent = 'All five windows are back. Choose Backdrop and press + twice to keep three in view.';
    } else if (count === 1) {
      caption.textContent = 'Browser stays in place. Press + twice to reveal Notes and Terminal.';
    } else if (count === 2) {
      caption.textContent = 'Notes is now beside Browser. Press + to reveal Terminal.';
    } else if (count === 3) {
      caption.textContent = 'Three windows in view. Try − to cover Terminal or + to reveal Editor.';
    } else if (count === 4) {
      caption.textContent = 'Editor is visible behind Browser. Press + to reveal Calculator.';
    } else {
      caption.textContent = 'All five windows are in front. Press − to cover Calculator.';
    }
  }

  function exit() {
    show('desktop');
    demo.querySelector('[data-mode="desktop"]').focus({ preventScroll: true });
  }
  for (const button of modes) {
    button.addEventListener('click', () => {
      button.focus({ preventScroll: true });
      show(button.dataset.mode);
    });
  }
  for (const button of steps) {
    button.addEventListener('click', () => {
      show('backdrop', count + Number(button.dataset.step));
      if (button.disabled) controls.querySelector('button:enabled').focus({ preventScroll: true });
    });
  }
  controls.querySelector('[data-close]').addEventListener('click', exit);
  cover.addEventListener('click', () => { if (screen.dataset.mode === 'solo') exit(); });
  demo.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && screen.dataset.mode === 'solo') exit();
  });
  show('backdrop', 3);
  demo.hidden = false;
})();
