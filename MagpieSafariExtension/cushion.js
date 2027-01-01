// Cumulus for Safari — the picture gives way when it is chosen.
//
// Like a cushion under a finger: it sinks a little around the click and comes back
// (design/select-motion/cushion.html, "3. Tüy gibi"). Drawn with WebGL, which Safari
// runs on Metal. It lies over the picture only while it moves; the page is not touched.
// Where the picture's pixels can't be read, nothing plays and only the frame appears.

globalThis.CumulusCushion ??= (() => {
  const MS = 900;
  const BACK = 1.7; // times faster when a choice is taken back
  const DEPTH = 0.1;
  const SWELL = 0;
  const MAX_PIXELS = 2560;
  const isCalm = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

  const VERTEX = `#version 300 es
    uniform vec2 size; out vec2 p;
    void main() { vec2 c = vec2(gl_VertexID & 1, gl_VertexID >> 1); p = c * size; gl_Position = vec4(c.x * 2. - 1., 1. - c.y * 2., 0, 1); }`;
  const FRAGMENT = `#version 300 es
    precision highp float;
    uniform sampler2D tex;
    uniform vec2 size, click, feel; // points, y down; how deep it sinks, how much it swells back
    uniform float t;
    in vec2 p; out vec4 color;
    float soft(float x) { x = clamp(x, 0., 1.); return x * x * (3. - 2. * x); }
    void main() {
      vec2 away = p - click; float d = length(away);
      // Both moves start and stop at rest, and the second begins inside the first: no jolt.
      float down = sin(3.14159 * clamp(t / .66, 0., 1.)), up = sin(3.14159 * clamp((t - .40) / .60, 0., 1.));
      float a = feel.x * (down * down - feel.y * up * up);
      float s = min(size.x, size.y) * .62;
      // Pinned at the edges, so the outline stays still.
      vec2 q = p / size;
      a *= exp(-d * d / (s * s)) * soft(q.x * (1. - q.x) * 7.) * soft(q.y * (1. - q.y) * 7.);
      color = texture(tex, (p + away * a) / size); // premultiplied
      // The hollow is a little darker on the side of the light, a little brighter across.
      float light = -a * d / s * dot(away / max(d, .001), vec2(-.6, -.8)) * .42;
      color.rgb = light > 0. ? color.rgb + (color.a - color.rgb) * light : color.rgb * (1. + light);
    }`;

  // -------------------------------------------------------------------------
  // One WebGL canvas draws for every picture: browsers allow only a few.

  let stage;
  let gl; // undefined: not tried yet; null: not available
  let at;

  function start() {
    if (gl !== undefined && !gl?.isContextLost()) return gl;
    stage = document.createElement("canvas");
    gl = stage.getContext("webgl2", { premultipliedAlpha: true, antialias: false, depth: false });
    if (!gl) return null;
    const program = gl.createProgram();
    for (const [type, code] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]]) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, code);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return (gl = null);
    gl.useProgram(program);
    at = Object.fromEntries(["size", "click", "feel", "t"].map((name) => [name, gl.getUniformLocation(program, name)]));
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
    return gl;
  }

  // -------------------------------------------------------------------------
  // The pixels. Another site's picture can't be read on the page; the background
  // script gets it. Asked for while the pointer is still on its way to the click.

  const sources = new Map(); // key → an image to draw, null when there is none, or the wait for it
  const KEPT = 12;

  const probe = document.createElement("canvas");
  probe.width = probe.height = 1;

  function isReadable(image) {
    try {
      const pen = probe.getContext("2d", { willReadFrequently: true });
      pen.drawImage(image, 0, 0, 1, 1);
      pen.getImageData(0, 0, 1, 1);
      return true;
    } catch {
      probe.width = 1; // a canvas that has seen a foreign picture stays closed
      return false;
    }
  }

  /// A video is read at the moment of the click: it moves.
  const own = ({ el, key }) => {
    if (el.tagName === "VIDEO") return el.readyState >= 2 && isReadable(el) ? el : null;
    return el.tagName === "IMG" && el.complete && el.naturalWidth && (el.currentSrc || el.src) === key && isReadable(el) ? el : null;
  };

  function prepare(picture) {
    if (!picture?.el || isCalm() || picture.el.tagName === "VIDEO" || sources.has(picture.key) || !start()) return;
    if (own(picture)) return;
    const { key } = picture;
    const loading = (async () => {
      try {
        const { dataBase64, mime } = (await browser.runtime.sendMessage({ type: "pixels", src: key })) || {};
        if (!dataBase64) return null;
        return await createImageBitmap(new Blob([Uint8Array.from(atob(dataBase64), (c) => c.charCodeAt(0))], { type: mime }));
      } catch {
        return null;
      }
    })();
    sources.set(key, loading);
    loading.then((image) => sources.get(key) === loading && sources.set(key, image));
    if (sources.size > KEPT) sources.delete(sources.keys().next().value);
  }

  const lengthOf = (text, whole) => (text.endsWith("%") ? (parseFloat(text) / 100) * whole : parseFloat(text) || 0);

  /// The picture as it stands on the page: its box, cropped the way the page crops it.
  function still(picture) {
    const { el } = picture;
    const ready = own(picture) || sources.get(picture.key);
    const image = ready instanceof Promise ? null : ready;
    if (!image) return null;
    const style = getComputedStyle(el);
    const side = (name) => (parseFloat(style[`border${name}Width`]) || 0) + (parseFloat(style[`padding${name}`]) || 0);
    const box = el.getBoundingClientRect();
    // Turned or scaled by the page: the copy would not lie on it.
    if (Math.abs(el.offsetWidth - box.width) > 1.5 || Math.abs(el.offsetHeight - box.height) > 1.5) return null;
    const isBackground = el.tagName !== "IMG" && el.tagName !== "VIDEO";
    const inset = isBackground ? [0, 0, 0, 0] : [side("Top"), side("Right"), side("Bottom"), side("Left")];
    const width = box.width - inset[1] - inset[3];
    const height = box.height - inset[0] - inset[2];
    const w = image.videoWidth || image.naturalWidth || image.width;
    const h = image.videoHeight || image.naturalHeight || image.height;
    if (width < 1 || height < 1 || !w || !h) return null;

    let fit = style.objectFit;
    let place = style.objectPosition;
    if (isBackground) {
      if (style.backgroundImage.split("url(").length !== 2 || /gradient/.test(style.backgroundImage)) return null;
      fit = style.backgroundSize;
      place = style.backgroundPosition;
      if (fit !== "cover" && fit !== "contain") return null;
    }
    const cover = Math.max(width / w, height / h);
    const contain = Math.min(width / w, height / h);
    const scale = { cover, contain, none: 1, "scale-down": Math.min(1, contain) }[fit];
    const drawn = scale ? [w * scale, h * scale] : [width, height];
    const [x = "50%", y = "50%"] = place.split(" ");
    const left = lengthOf(x, width - drawn[0]);
    const top = lengthOf(y, height - drawn[1]);

    const sharp = Math.min(devicePixelRatio || 1, 2, MAX_PIXELS / Math.max(width, height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.round(width * sharp);
    canvas.height = Math.round(height * sharp);
    try {
      const pen = canvas.getContext("2d");
      pen.imageSmoothingQuality = "high";
      pen.scale(canvas.width / width, canvas.height / height);
      pen.drawImage(image, left, top, ...drawn);
    } catch {
      return null;
    }
    return { canvas, width, height, inset };
  }

  /// What the page lets show: boxes around the picture cut it off and round its corners.
  function windowOn(el, area) {
    const cut = { left: area.left, top: area.top, right: area.left + area.width, bottom: area.top + area.height };
    let radius = parseFloat(getComputedStyle(el).borderTopLeftRadius) || 0;
    for (let up = el.parentElement; up && up !== document.body && up !== document.documentElement; up = up.parentElement) {
      const style = getComputedStyle(up);
      if (style.overflowX === "visible" && style.overflowY === "visible") continue;
      const r = up.getBoundingClientRect();
      const touches = Math.abs(r.left - cut.left) < 2 || r.left > cut.left;
      if (touches) radius = Math.max(radius, parseFloat(style.borderTopLeftRadius) || 0);
      cut.left = Math.max(cut.left, r.left);
      cut.top = Math.max(cut.top, r.top);
      cut.right = Math.min(cut.right, r.right);
      cut.bottom = Math.min(cut.bottom, r.bottom);
    }
    return { ...cut, radius };
  }

  /// A bar that stays in place while the page scrolls must not disappear under the copy.
  function isUnderBar(el) {
    const r = el.getBoundingClientRect();
    for (const fx of [0.05, 0.5, 0.95]) {
      for (const fy of [0.03, 0.5, 0.97]) {
        const top = document.elementsFromPoint(r.left + r.width * fx, r.top + r.height * fy).find((e) => e.localName !== "cumulus-menu");
        for (let e = top; e && !e.contains(el); e = e.parentElement) if (/fixed|sticky/.test(getComputedStyle(e).position)) return true;
      }
    }
    return false;
  }

  // -------------------------------------------------------------------------
  // Playing

  const playing = new Map(); // element → its run
  let frame = 0;
  let last = 0;

  /// `click`: where, in the window. `isOn`: chosen, or taken back.
  function play(picture, click, isOn, layer) {
    const { el } = picture;
    const now = playing.get(el);
    // Caught halfway, it turns round where it is.
    if (now) return void (now.isOn = isOn);
    if (isCalm() || !start() || isUnderBar(el)) return;
    const copy = still(picture);
    if (!copy) return;

    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    try {
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, copy.canvas);
    } catch {
      return void gl.deleteTexture(texture);
    }
    for (const [name, value] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, name, value);

    const r = el.getBoundingClientRect();
    const spot = [click.x - r.left - copy.inset[3], click.y - r.top - copy.inset[0]];
    const { canvas } = copy;
    canvas.className = "cushion";
    Object.assign(canvas.style, { width: `${copy.width}px`, height: `${copy.height}px`, opacity: 0 });
    layer.prepend(canvas);
    playing.set(el, { ...copy, el, texture, spot, isOn, t: isOn ? 0 : 1, pen: canvas.getContext("2d") });
    if (!frame) {
      last = performance.now();
      frame = requestAnimationFrame(tick);
    }
  }

  function tick(now) {
    const ms = Math.min(Math.max(now - last, 0), 40);
    last = now;
    for (const run of playing.values()) {
      run.t += (ms / MS) * (run.isOn ? 1 : -BACK);
      if (run.t >= 1 || run.t <= 0 || !run.el.isConnected || gl.isContextLost()) end(run);
      else draw(run);
    }
    frame = playing.size ? requestAnimationFrame(tick) : 0;
  }

  function draw(run) {
    const { canvas, width, height, inset, spot, t, el } = run;
    const [w, h] = [canvas.width, canvas.height];
    if (stage.width < w || stage.height < h) {
      stage.width = Math.max(stage.width, w);
      stage.height = Math.max(stage.height, h);
    }
    gl.viewport(0, stage.height - h, w, h);
    gl.bindTexture(gl.TEXTURE_2D, run.texture);
    gl.uniform2f(at.size, width, height);
    gl.uniform2f(at.click, ...spot);
    gl.uniform2f(at.feel, DEPTH, SWELL);
    gl.uniform1f(at.t, t);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    run.pen.setTransform(1, 0, 0, 1, 0, 0);
    run.pen.clearRect(0, 0, w, h);
    run.pen.drawImage(stage, 0, 0, w, h, 0, 0, w, h);

    // The page may scroll meanwhile.
    const r = el.getBoundingClientRect();
    const area = { left: r.left + inset[3], top: r.top + inset[0], width, height };
    const cut = windowOn(el, area);
    const edges = [cut.top - area.top, area.left + width - cut.right, area.top + height - cut.bottom, cut.left - area.left];
    canvas.style.transform = `translate(${area.left}px, ${area.top}px)`;
    canvas.style.clipPath = `inset(${edges.map((e) => `${Math.max(0, e)}px`).join(" ")} round ${cut.radius}px)`;
    // Labels the page lays over the picture melt away and come back.
    canvas.style.opacity = Math.min(1, t / 0.08, (1 - t) / 0.08);
  }

  function end(run) {
    run.canvas.remove();
    gl.deleteTexture(run.texture);
    playing.delete(run.el);
  }

  function stop() {
    cancelAnimationFrame(frame);
    frame = 0;
    for (const run of playing.values()) end(run);
    sources.clear();
  }

  return { prepare, play, stop };
})();
