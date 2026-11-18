// The Mac panel. The curve math, the spectrum and the one shared sound are copied from ux-proposals.js.

const sampleRateHz = 48_000;
const rangeDb = 15;
const ticksHz = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10_000, 20_000];
const majorTicksHz = [100, 1000, 10_000];

const regions = [
  { lowHz: 20, highHz: 60, name: "Sub" },
  { lowHz: 60, highHz: 250, name: "Bass" },
  { lowHz: 250, highHz: 500, name: "Low mids" },
  { lowHz: 500, highHz: 2000, name: "Mids" },
  { lowHz: 2000, highHz: 6000, name: "Presence" },
  { lowHz: 6000, highHz: 20_000, name: "Treble" },
];

const zooms = { all: [20, 20_000], lows: [20, 400], mids: [200, 5000], highs: [2000, 20_000] };
const earText = "Preamp: 0.0 dB\nFilter 1: ON PK Fc 94 Hz Gain -5.0 dB Q 1.60\nFilter 2: ON PK Fc 7732 Hz Gain -3.0 dB Q 2.85";
const tasteText = "Preamp: 0.0 dB\nFilter 1: ON LSC Fc 60 Hz Gain 2.0 dB Q 0.70\nFilter 2: ON PK Fc 3000 Hz Gain -1.5 dB Q 1.40";
const layerNames = { headphone: "Headphone", ear: "My ear", taste: "Taste" };

const headphoneBands = [
  { on: true, type: "LSC", frequencyHz: 105, gainDb: -2.6, q: 0.7 },
  { on: true, type: "PK", frequencyHz: 250, gainDb: -2.5, q: 1.13 },
  { on: true, type: "PK", frequencyHz: 539, gainDb: 1.6, q: 2.6 },
  { on: true, type: "PK", frequencyHz: 4491, gainDb: 3.3, q: 5.83 },
  { on: true, type: "PK", frequencyHz: 5617, gainDb: 6, q: 2.71 },
  { on: true, type: "HSC", frequencyHz: 10_000, gainDb: 1.1, q: 0.7 },
];

let tickCount = 0;

function clampNumber(value, low, high) {
  return Math.min(Math.max(value, low), high);
}

function hzLabel(frequencyHz) {
  if (frequencyHz >= 1000) return `${Math.round(frequencyHz / 100) / 10}k`;
  return `${Math.round(frequencyHz)}`;
}

function signedDb(gainDb) {
  return `${gainDb > 0 ? "+" : ""}${gainDb.toFixed(1)}`;
}

// b0 b1 b2 a0 a1 a2 from the RBJ Audio EQ Cookbook
function coefficients(band) {
  const omega = (2 * Math.PI * band.frequencyHz) / sampleRateHz;
  const cosine = Math.cos(omega);
  const alpha = Math.sin(omega) / (2 * band.q);
  const amplitude = 10 ** ((band.gainDb || 0) / 40);
  const root = 2 * Math.sqrt(amplitude) * alpha;
  const up = amplitude + 1;
  const down = amplitude - 1;
  const formulas = {
    PK: () => [1 + alpha * amplitude, -2 * cosine, 1 - alpha * amplitude, 1 + alpha / amplitude, -2 * cosine, 1 - alpha / amplitude],
    LSC: () => [
      amplitude * (up - down * cosine + root), 2 * amplitude * (down - up * cosine), amplitude * (up - down * cosine - root),
      up + down * cosine + root, -2 * (down + up * cosine), up + down * cosine - root,
    ],
    HSC: () => [
      amplitude * (up + down * cosine + root), -2 * amplitude * (down + up * cosine), amplitude * (up + down * cosine - root),
      up - down * cosine + root, 2 * (down - up * cosine), up - down * cosine - root,
    ],
    HP: () => [(1 + cosine) / 2, -(1 + cosine), (1 + cosine) / 2, 1 + alpha, -2 * cosine, 1 - alpha],
    LP: () => [(1 - cosine) / 2, 1 - cosine, (1 - cosine) / 2, 1 + alpha, -2 * cosine, 1 - alpha],
    BP: () => [alpha, 0, -alpha, 1 + alpha, -2 * cosine, 1 - alpha],
    NO: () => [1, -2 * cosine, 1, 1 + alpha, -2 * cosine, 1 - alpha],
    AP: () => [1 - alpha, -2 * cosine, 1 + alpha, 1 + alpha, -2 * cosine, 1 - alpha],
  };
  formulas.LSF = formulas.LSC;
  formulas.HSF = formulas.HSC;

  return formulas[band.type]();
}

function bandDb(band, frequencyHz) {
  const [b0, b1, b2, a0, a1, a2] = coefficients(band);
  const omega = (2 * Math.PI * frequencyHz) / sampleRateHz;
  const real = (c0, c1, c2) => c0 + c1 * Math.cos(omega) + c2 * Math.cos(2 * omega);
  const imaginary = (c1, c2) => -(c1 * Math.sin(omega) + c2 * Math.sin(2 * omega));
  const top = Math.hypot(real(b0, b1, b2), imaginary(b1, b2));
  const bottom = Math.hypot(real(a0, a1, a2), imaginary(a1, a2));

  return 20 * Math.log10(top / bottom);
}

function octavesFromQ(q) {
  return (2 / Math.LN2) * Math.asinh(1 / (2 * q));
}

function qFromOctaves(octaves) {
  return 1 / (2 * Math.sinh((Math.LN2 / 2) * octaves));
}

function spectrumDb(frequencyHz) {
  const octave = Math.log2(frequencyHz / 20);
  const tilt = -22 - octave * 3.2;
  const kick = 10 * Math.exp(-2 * Math.log2(frequencyHz / 70) ** 2);
  const voice = 7 * Math.exp(-(Math.log2(frequencyHz / 1800) ** 2));
  const rolloff = frequencyHz > 16_000 ? -(frequencyHz - 16_000) / 200 : 0;
  const wobble = 3 * Math.sin(octave * 3.1 + tickCount * 0.7) + 2 * Math.sin(octave * 7.3 - tickCount * 1.3);

  return Math.max(tilt + kick + voice + rolloff + wobble, -90);
}

// Reads "Filter 1: ON PK Fc 94 Hz Gain -5.0 dB Q 1.60" lines, as the extension does.
function parseAutoEqText(text, layer) {
  const bands = [];
  for (const line of text.split("\n")) {
    const words = line.trim().split(" ").filter((word) => word !== "");
    if ((words[0] || "").toLowerCase() !== "filter") continue;
    const readAfter = (name) => Number(words[words.findIndex((word) => word.toLowerCase() === name) + 1]);
    bands.push({ on: words[2] === "ON", type: words[3], frequencyHz: readAfter("fc"), gainDb: readAfter("gain") || 0, q: readAfter("q") || 0.71, layer });
  }

  return bands;
}

const entities = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" };

function escapeHtml(text) {
  return String(text).replace(/[&<>"]/g, (character) => entities[character]);
}

function classList(base, flags) {
  const names = [base];

  for (const [name, isSet] of Object.entries(flags)) if (isSet) names.push(name);

  return names.join(" ");
}

function actAttributes({ act, value, title, extra }) {
  const parts = [""];

  if (act) parts.push(`data-act="${act}"`);
  if (value !== undefined && value !== null) parts.push(`data-value="${escapeHtml(value)}"`);
  if (title) parts.push(`title="${escapeHtml(title)}"`);
  if (extra) parts.push(extra);

  return parts.join(" ");
}

function iconHtml(name) {
  return `<svg class="ui-icon" aria-hidden="true"><use href="#icon-${name}"/></svg>`;
}

// The twelve primitives. Each returns markup, and every screen below is only these, put together.
const ui = {
  button({ label = "", act, value, title, variant = "plain", size, icon, href, isOn, isHeld, isDisabled, isWide, tone, extra }) {
    const className = classList(`ui-button ui-button--${variant}`, {
      [`ui-button--${size}`]: Boolean(size),
      "ui-button--wide": isWide,
      "ui-button--icon": Boolean(icon) && label === "",
      "is-on": isOn,
      "is-held": isHeld,
      [`tone-${tone}`]: Boolean(tone),
    });
    const content = `${icon ? iconHtml(icon) : ""}${label === "" ? "" : `<span>${escapeHtml(label)}</span>`}`;

    if (href) return `<a class="${className}" href="${href}" target="_blank" rel="noopener"${actAttributes({ title })}>${content}</a>`;

    const pressed = isOn === undefined ? "" : ` aria-pressed="${isOn}"`;
    const name = icon && label === "" && title ? ` aria-label="${escapeHtml(title)}"` : "";

    return `<button type="button" class="${className}"${actAttributes({ act, value, title, extra })}${pressed}${name}${isDisabled ? " disabled" : ""}>${content}</button>`;
  },

  switch({ isOn, act, value, title, isDisabled }) {
    return `<button type="button" class="ui-switch" role="switch" aria-checked="${Boolean(isOn)}"${actAttributes({ act, value, title })}${title ? ` aria-label="${escapeHtml(title)}"` : ""}${isDisabled ? " disabled" : ""}><span class="ui-switch__knob"></span></button>`;
  },

  listRow({ name = "", detail, lead = "", badge = "", cells, act, value, title, variant, isSelected, isMuted, isHead, trail = "" }) {
    const isSingle = !detail && !cells && variant !== "dense";
    const className = classList("ui-list-row", { [`ui-list-row--${variant}`]: Boolean(variant), "is-selected": isSelected, "is-muted": isMuted, "is-head": isHead, "ui-list-row--single": isSingle });
    const detailHtml = detail ? `<span class="ui-list-row__detail">${escapeHtml(detail)}</span>` : "";
    const text = cells
      ? cells.map((cell) => `<span class="ui-list-row__cell">${cell}</span>`).join("")
      : `<span class="ui-list-row__text"><span class="ui-list-row__name"><span>${escapeHtml(name)}</span>${badge}</span>${detailHtml}</span>`;
    const tag = act ? "button" : "div";
    const current = isSelected && act ? ' aria-current="true"' : "";
    const main = `<${tag} ${act ? 'type="button" ' : ""}class="ui-list-row__main"${actAttributes({ act, value, title })}${current}>${lead}${text}</${tag}>`;

    return `<div class="${className}">${main}${trail ? `<span class="ui-list-row__trail">${trail}</span>` : ""}</div>`;
  },

  stackRow({ tone, lead = "", caption = "", name = "", extra = "", trail = "", isOff, isEmpty, title = "", isStacked }) {
    const isSingle = caption === "" && !isStacked;
    const className = classList("ui-stack-row", { [`tone-${tone}`]: Boolean(tone), "has-bar": Boolean(tone), "is-off": isOff, "is-empty": isEmpty, "ui-stack-row--single": isSingle, "ui-stack-row--stacked": isStacked });
    const leadHtml = lead ? `<span class="ui-stack-row__lead">${lead}</span>` : "";
    const trailHtml = trail ? `<span class="ui-stack-row__trail">${trail}</span>` : "";
    const captionHtml = caption === "" ? "" : `<span class="ui-stack-row__caption">${caption}</span>`;
    const titleAttr = title ? ` title="${escapeHtml(title)}"` : "";

    return `<div class="${className}"${titleAttr}>${leadHtml}<span class="ui-stack-row__body">${captionHtml}<span class="ui-stack-row__name">${name}</span>${extra}</span>${trailHtml}</div>`;
  },

  sectionHeader({ variant = "eyebrow", label, caption, step, tone, count, trail = "", title = "" }) {
    const toneClass = tone ? ` tone-${tone}` : "";
    const titleAttr = title ? ` title="${escapeHtml(title)}"` : "";

    if (variant === "eyebrow") {
      const counter = count === undefined ? "" : `<span class="ui-section-header__count">${escapeHtml(count)}</span>`;
      return `<div class="ui-section-header ui-section-header--eyebrow${toneClass}"${titleAttr}><span class="ui-section-header__label">${escapeHtml(label)}</span>${counter}<span class="ui-section-header__rule"></span>${trail}</div>`;
    }

    const mark = step === undefined ? "" : ui.badge({ kind: "step", label: step, tone });
    const captionHtml = caption ? `<span class="ui-section-header__caption">${escapeHtml(caption)}</span>` : "";

    return `<div class="ui-section-header ui-section-header--${variant}${toneClass}"${titleAttr}>${mark}<span class="ui-section-header__text"><span class="ui-section-header__title">${escapeHtml(label)}</span>${captionHtml}</span>${trail}</div>`;
  },

  segmented({ items, current, act, variant = "pill", title }) {
    const buttons = items.map(([key, label]) => {
      const isCurrent = key === current;
      return `<button type="button" role="radio" aria-checked="${isCurrent}" class="ui-segmented__item${isCurrent ? " is-current" : ""}" data-act="${act}" data-value="${key}">${escapeHtml(label)}</button>`;
    });

    return `<div class="ui-segmented ui-segmented--${variant}" role="radiogroup"${title ? ` aria-label="${escapeHtml(title)}"` : ""}>${buttons.join("")}</div>`;
  },

  sliderRow({ label, hint, amount, min, max, step, act, key, trail = "", title }) {
    const share = (number) => ((clampNumber(number, min, max) - min) / (max - min)) * 100;
    const fill = readSliderFill(share(0), share(amount));
    const trailHtml = trail ? `<span class="ui-slider-row__trail">${trail}</span>` : "";
    const hintHtml = hint ? `<small>${escapeHtml(hint)}</small>` : "";

    return `<div class="ui-slider-row${trail ? " ui-slider-row--trail" : ""}"><span class="ui-slider-row__label"><span>${escapeHtml(label)}</span>${hintHtml}</span><input type="range" class="ui-slider-row__range" min="${min}" max="${max}" step="${step}" value="${amount}" style="${fill}" aria-label="${escapeHtml(label)}"${actAttributes({ act, value: key, title })} /><output class="ui-slider-row__value">${signedDb(amount)} dB</output>${trailHtml}</div>`;
  },

  chip({ label, number, tone, act, value, title, variant = "band", isOn, isMuted, icon }) {
    const className = classList(`ui-chip ui-chip--${variant}`, { "is-on": isOn, "is-muted": isMuted, [`tone-${tone}`]: Boolean(tone) });
    const mark = number === undefined ? "" : `<i class="ui-chip__mark">${number}</i>`;
    const glyph = icon ? iconHtml(icon) : "";
    const tag = act ? "button" : "span";
    const pressed = isOn !== undefined && act ? ` aria-pressed="${isOn}"` : "";

    return `<${tag} ${act ? 'type="button" ' : ""}class="${className}"${actAttributes({ act, value, title })}${pressed}>${mark}${glyph}<span>${escapeHtml(label)}</span></${tag}>`;
  },

  field({ kind = "text", amount = "", placeholder = "", act, key, label, options = [], unit = "", steps, stepTitles = [], title, rows = 4, isReadOnly }) {
    const prefix = label ? `<span class="ui-field__prefix">${escapeHtml(label)}</span>` : "";

    if (kind === "area") {
      return `<textarea class="ui-field ui-field--area" spellcheck="false" rows="${rows}" placeholder="${escapeHtml(placeholder)}"${actAttributes({ act, value: key, title })}${isReadOnly ? " readonly" : ""}>${escapeHtml(amount)}</textarea>`;
    }

    if (kind === "select") {
      const choices = options.map(([optionValue, optionLabel, isPlaceholder]) => `<option value="${escapeHtml(optionValue)}"${optionValue === amount ? " selected" : ""}${isPlaceholder ? " disabled" : ""}>${escapeHtml(optionLabel)}</option>`);
      return `<label class="ui-field ui-field--select">${prefix}<select class="ui-field__control"${actAttributes({ act, value: key, title })}>${choices.join("")}</select>${iconHtml("chevron")}</label>`;
    }

    if (kind === "stepper") {
      const minus = ui.button({ variant: "quiet", icon: "minus", act: steps, value: `${key}:-1`, title: stepTitles[0] });
      const plus = ui.button({ variant: "quiet", icon: "plus", act: steps, value: `${key}:1`, title: stepTitles[1] });
      return `<div class="ui-field ui-field--stepper">${minus}<label class="ui-field__middle"><input class="ui-field__control" inputmode="decimal" value="${escapeHtml(amount)}" aria-label="${escapeHtml(unit)}"${actAttributes({ act, value: key })} /><small>${escapeHtml(unit)}</small></label>${plus}</div>`;
    }

    const icon = kind === "search" ? iconHtml("search") : "";
    const type = kind === "search" ? "search" : "text";
    const isLocked = kind === "code" || isReadOnly;

    return `<label class="ui-field ui-field--${kind}">${icon}${prefix}<input class="ui-field__control" type="${type}" value="${escapeHtml(amount)}" placeholder="${escapeHtml(placeholder)}" spellcheck="false"${actAttributes({ act, value: key, title })}${isLocked ? " readonly" : ""} /></label>`;
  },

  expander({ variant = "drawer", isOpen, body, summary, act, key, count }) {
    if (variant === "drawer") return isOpen ? `<div class="ui-expander ui-expander--drawer">${body}</div>` : "";

    const counter = count === undefined ? "" : `<span class="ui-expander__count">${escapeHtml(count)}</span>`;
    const bodyHtml = isOpen ? `<div class="ui-expander__body">${body}</div>` : "";

    return `<div class="ui-expander ui-expander--disclosure${isOpen ? " is-open" : ""}"><button type="button" class="ui-expander__summary" aria-expanded="${Boolean(isOpen)}"${actAttributes({ act, value: key })}>${iconHtml("chevron")}<span>${escapeHtml(summary)}</span>${counter}</button>${bodyHtml}</div>`;
  },

  badge({ label = "", tone = "muted", kind = "pill", key, title }) {
    const className = `ui-badge ui-badge--${kind} tone-${tone}${key ? ` ui-badge--key-${key}` : ""}`;
    const mark = kind === "dot" || kind === "key" ? '<i class="ui-badge__mark"></i>' : "";
    const text = label === "" ? "" : `<span>${escapeHtml(label)}</span>`;

    return `<span class="${className}"${title ? ` title="${escapeHtml(title)}"` : ""}>${mark}${text}</span>`;
  },
};

// A dB slider fills from 0 dB to its value, so a cut and a boost read apart at a glance.
function readSliderFill(zeroShare, valueShare) {
  return `--low:${Math.min(zeroShare, valueShare).toFixed(2)}%;--high:${Math.max(zeroShare, valueShare).toFixed(2)}%`;
}

const roles = ["headphone", "ear", "taste"];
const emptyNames = { headphone: "Flat", ear: "No ear tuning", taste: "No taste" };
const sliderSpecs = [
  { key: "bass", label: "Bass", hint: "Below 120 Hz", type: "LSC", frequencyHz: 105, q: 0.71 },
  { key: "vocals", label: "Vocals", hint: "Around 1.5 kHz", type: "PK", frequencyHz: 1500, q: 0.7 },
  { key: "treble", label: "Treble", hint: "Above 3.5 kHz", type: "HSC", frequencyHz: 3500, q: 0.71 },
];
const sliderRangeDb = [-6, 6];
const preampRangeDb = [-24, 12];
const bandGainRangeDb = [-20, 20];
const bandQRange = [0.1, 18];
const gainStepDb = 0.5;
const qStepRatio = 1.12;
const dragStartPx = 5;
const clipMarginDb = 0.05;

const bandKinds = {
  PK: { label: "Peak", tone: "peak", hasGain: true, hasQ: true, isCommon: true },
  LSC: { label: "Low shelf", tone: "shelf", hasGain: true, hasQ: false, isCommon: true },
  HSC: { label: "High shelf", tone: "shelf", hasGain: true, hasQ: false, isCommon: true },
  HP: { label: "Low cut", tone: "cut", hasGain: false, hasQ: false, isCommon: true },
  LP: { label: "High cut", tone: "cut", hasGain: false, hasQ: false, isCommon: true },
  LSF: { label: "Low shelf (slope)", tone: "shelf", hasGain: true, hasQ: false },
  HSF: { label: "High shelf (slope)", tone: "shelf", hasGain: true, hasQ: false },
  BP: { label: "Band pass", tone: "cut", hasGain: false, hasQ: true },
  NO: { label: "Notch", tone: "cut", hasGain: false, hasQ: true },
  AP: { label: "All pass", tone: "cut", hasGain: false, hasQ: true },
};

const hd600Bands = [
  { on: true, type: "LSC", frequencyHz: 105, gainDb: 6.3, q: 0.7 },
  { on: true, type: "PK", frequencyHz: 160, gainDb: -2.6, q: 0.45 },
  { on: true, type: "PK", frequencyHz: 2700, gainDb: -2.1, q: 2.2 },
  { on: true, type: "PK", frequencyHz: 5900, gainDb: 3.2, q: 3.8 },
  { on: true, type: "HSC", frequencyHz: 10_000, gainDb: 2.4, q: 0.7 },
];
const podcastBands = [{ on: true, type: "HP", frequencyHz: 90, gainDb: 0, q: 0.7 }, { on: true, type: "PK", frequencyHz: 3000, gainDb: 2.5, q: 1 }];
const olderEarBands = [{ on: true, type: "PK", frequencyHz: 110, gainDb: -3.5, q: 1.2 }, { on: true, type: "PK", frequencyHz: 6800, gainDb: -2, q: 3 }];

const targetSets = {
  "GRAS 43AG-7": ["Harman over-ear 2018", "Harman over-ear 2013", "Diffuse field"],
  "GRAS RA0045": ["Harman in-ear 2019", "Diffuse field"],
  "HMS II.3": ["Rtings"],
};

// The bands that move a headphone from its first target to another, as fitTargetChange does in the extension.
const targetMoves = {
  "Harman over-ear 2013": [{ on: true, type: "LSC", frequencyHz: 105, gainDb: -1.5, q: 0.71 }],
  "Diffuse field": [{ on: true, type: "LSC", frequencyHz: 105, gainDb: -4, q: 0.71 }, { on: true, type: "PK", frequencyHz: 3000, gainDb: 2, q: 1.2 }],
};

const autoEqIndex = [
  { id: "oratory-hd600", name: "Sennheiser HD 600", source: "oratory1990", form: "Over-ear", rig: "GRAS 43AG-7", isPick: true, bands: hd600Bands },
  { id: "crinacle-hd600", name: "Sennheiser HD 600", source: "Crinacle", form: "Over-ear", rig: "GRAS 43AG-7", bands: [{ on: true, type: "LSC", frequencyHz: 105, gainDb: 5.6, q: 0.7 }, { on: true, type: "PK", frequencyHz: 3100, gainDb: -1.6, q: 2 }] },
  { id: "rtings-hd600", name: "Sennheiser HD 600", source: "Rtings", form: "Over-ear", rig: "HMS II.3", bands: [{ on: true, type: "LSC", frequencyHz: 105, gainDb: 4.8, q: 0.7 }] },
  { id: "oratory-hd650", name: "Sennheiser HD 650", source: "oratory1990", form: "Over-ear", rig: "GRAS 43AG-7", isPick: true, bands: [{ on: true, type: "LSC", frequencyHz: 105, gainDb: 5.9, q: 0.7 }, { on: true, type: "PK", frequencyHz: 5400, gainDb: 3.6, q: 3.1 }] },
  { id: "oratory-n700", name: "AKG N700NC M2", source: "oratory1990", form: "Over-ear", rig: "GRAS 43AG-7", isPick: true, bands: headphoneBands },
  { id: "oratory-xm4", name: "Sony WH-1000XM4", source: "oratory1990", form: "Over-ear", rig: "GRAS 43AG-7", isPick: true, bands: [{ on: true, type: "LSC", frequencyHz: 105, gainDb: -4.2, q: 0.7 }, { on: true, type: "PK", frequencyHz: 3500, gainDb: 4, q: 1.8 }] },
  { id: "oratory-wf", name: "Sony WF-1000XM4", source: "oratory1990", form: "In-ear", rig: "GRAS RA0045", isPick: true, bands: [{ on: true, type: "LSC", frequencyHz: 105, gainDb: -2.2, q: 0.7 }, { on: true, type: "PK", frequencyHz: 7200, gainDb: 3.4, q: 2.4 }] },
  { id: "rtings-airpods", name: "Apple AirPods Pro 2", source: "Rtings", form: "In-ear", rig: "HMS II.3", isPick: true, bands: [{ on: true, type: "PK", frequencyHz: 4200, gainDb: 2.8, q: 1.6 }] },
];

const starterSounds = [
  { name: "Flat", bands: [] },
  { name: "Warm", bands: [{ on: true, type: "LSC", frequencyHz: 120, gainDb: 3, q: 0.71 }, { on: true, type: "HSC", frequencyHz: 8000, gainDb: -2, q: 0.71 }] },
  { name: "Clear vocals", bands: [{ on: true, type: "PK", frequencyHz: 2500, gainDb: 3, q: 1 }] },
  { name: "Night listening", bands: [{ on: true, type: "LSC", frequencyHz: 100, gainDb: -3, q: 0.71 }, { on: true, type: "HSC", frequencyHz: 6000, gainDb: -3, q: 0.71 }] },
];

function cloneBands(bands) {
  return bands.filter((band) => bandKinds[band.type]).map(({ on, type, frequencyHz, gainDb, q }) => ({ on, type, frequencyHz, gainDb, q }));
}

function newLayer(name, source, bands, autoEq) {
  return { name, source, on: true, bands: cloneBands(bands), isEdited: false, autoEq };
}

// The one sound every frame on the page reads. Each panel and the menu paint from it.
const sound = {
  heard: "all Mac audio",
  isPowered: true,
  isComparing: false,
  isLevelMatched: false,
  isAutoPreamp: true,
  preampDb: -6,
  sliders: { bass: 1.5, vocals: 0, treble: -1 },
  layers: {
    headphone: newLayer("AKG N700NC M2", "Saved", headphoneBands, { id: "oratory-n700", rig: "GRAS 43AG-7", target: "Harman over-ear 2018" }),
    ear: newLayer("Ear test, 12 Oct", "Saved", parseAutoEqText(earText)),
  },
  presets: {
    headphone: { "Sennheiser HD 600": cloneBands(hd600Bands), "AKG N700NC M2": cloneBands(headphoneBands) },
    ear: { "Ear test, 12 Oct": cloneBands(parseAutoEqText(earText)), "Ear test, 3 Sep": cloneBands(olderEarBands) },
    taste: { "Warm and smooth": cloneBands(parseAutoEqText(tasteText)), "Podcast voice": cloneBands(podcastBands) },
  },
  sets: [
    { name: "HD 600 home", parts: { headphone: "Sennheiser HD 600", ear: "Ear test, 12 Oct", taste: "Warm and smooth" }, sliders: { bass: 1.5, vocals: 0, treble: -1 } },
    { name: "AKG commute", parts: { headphone: "AKG N700NC M2", ear: null, taste: "Podcast voice" }, sliders: { bass: 2, vocals: 1, treble: 0 } },
    { name: "Flat and quick", parts: { headphone: null, ear: null, taste: null }, sliders: { bass: 0, vocals: 2, treble: 0 } },
  ],
  selectedBand: null,
  soloBand: null,
};

function listEntries() {
  return roles.flatMap((role) => (sound.layers[role] ? sound.layers[role].bands.map((band) => ({ role, band })) : []));
}

function readSelected() {
  const entries = listEntries();
  const index = entries.findIndex((entry) => entry.band === sound.selectedBand);

  return { index, entry: entries[index] };
}

function listSliderBands(sliders) {
  return sliderSpecs.filter((spec) => sliders[spec.key] !== 0).map((spec) => ({ on: true, type: spec.type, frequencyHz: spec.frequencyHz, gainDb: sliders[spec.key], q: spec.q }));
}

function listLayerBands() {
  return roles.flatMap((role) => {
    const layer = sound.layers[role];
    return layer && layer.on ? layer.bands.filter((band) => band.on) : [];
  });
}

function listPlayedBands() {
  return [...listLayerBands(), ...listSliderBands(sound.sliders)];
}

function isEqOff() {
  return sound.isComparing || !sound.isPowered;
}

// The heard config: A/B wins over Solo, as readHeardConfig does in the panel.
function listHeardBands() {
  if (isEqOff()) return [];
  if (sound.soloBand) return [{ ...sound.soloBand, on: true }];

  return listPlayedBands();
}

// Web Audio shelves and cuts take no Q, so the curve draws them with the fixed 1/sqrt(2) the API uses.
function toCurveBand(band) {
  return bandKinds[band.type].hasQ ? band : { ...band, q: Math.SQRT1_2 };
}

function sumDb(bands, frequencyHz) {
  return bands.reduce((total, band) => total + bandDb(toCurveBand(band), frequencyHz), 0);
}

function readPeakDb(bands) {
  let peakDb = 0;

  for (let index = 0; index <= 96; index += 1) peakDb = Math.max(peakDb, sumDb(bands, 20 * 1000 ** (index / 96)));

  return peakDb;
}

function readPreampDb() {
  return sound.isAutoPreamp ? -readPeakDb(listPlayedBands()) : sound.preampDb;
}

function canClip() {
  return sound.isPowered && readPeakDb(listPlayedBands()) + readPreampDb() > clipMarginDb;
}

// A fake output level, near what a loud track reads, that moves with the spectrum.
function readLevelDb() {
  const wobbleDb = 0.8 * Math.sin(tickCount * 0.9);
  const isMatched = sound.isComparing && sound.isLevelMatched && sound.isPowered;

  if (isEqOff() && !isMatched) return -15.9 + wobbleDb;

  return -14.4 + readPeakDb(listPlayedBands()) / 4 + readPreampDb() / 6 + wobbleDb;
}

function toAutoEqText(preampDb, bands) {
  const lines = [`Preamp: ${preampDb.toFixed(1)} dB`];

  bands.forEach((band, index) => {
    const gain = bandKinds[band.type].hasGain ? ` Gain ${band.gainDb.toFixed(1)} dB` : "";
    lines.push(`Filter ${index + 1}: ${band.on ? "ON" : "OFF"} ${band.type} Fc ${Math.round(band.frequencyHz)} Hz${gain} Q ${band.q.toFixed(2)}`);
  });

  return lines.join("\n");
}

function describeLayerName(layer) {
  return layer.isEdited ? `${layer.name}, edited` : layer.name;
}

function describeBandCount(bands) {
  return bands.length === 1 ? "1 band" : `${bands.length} bands`;
}

function describeMeasurement(item) {
  return [item.source, item.form, item.rig].join(" · ");
}

function isSavedPreset(role) {
  const layer = sound.layers[role];
  return Boolean(layer) && layer.source === "Saved" && Boolean(sound.presets[role][layer.name]);
}

function dropBandChoice() {
  sound.selectedBand = null;
  sound.soloBand = null;
}

function markEdited(role) {
  if (role && sound.layers[role]) sound.layers[role].isEdited = true;
}

function replaceLayer(role, name, source, bands, autoEq) {
  sound.layers[role] = newLayer(name, source, bands, autoEq);
  dropBandChoice();
  commit();
}

function addBand(role, frequencyHz, gainDb) {
  sound.layers[role] ??= newLayer(role === "ear" ? "My ear tuning" : "My taste", "Your bands", []);

  const band = { on: true, type: "PK", frequencyHz: Math.round(frequencyHz), gainDb: Math.round(gainDb * 10) / 10, q: 1.41 };

  sound.layers[role].bands.push(band);
  sound.selectedBand = band;
  markEdited(role);
  commit();
}

function loadAutoEq(item, target) {
  const firstTarget = targetSets[item.rig][0];
  const chosen = target || firstTarget;
  const moves = chosen === firstTarget ? [] : targetMoves[chosen] || [];

  replaceLayer("headphone", item.name, "AutoEQ", [...item.bands, ...moves], { id: item.id, rig: item.rig, target: chosen });
}

// A slot plays when its layer holds that saved preset unedited. An empty slot plays Flat or turns the layer off.
function isSlotPlaying(role, presetName) {
  const layer = sound.layers[role];
  const hasPreset = Boolean(presetName) && Boolean(sound.presets[role][presetName]);

  if (!hasPreset && role === "headphone") return Boolean(layer) && layer.bands.length === 0;
  if (!hasPreset) return !layer || !layer.on;

  return Boolean(layer) && layer.on && layer.source === "Saved" && layer.name === presetName && !layer.isEdited;
}

function findPlayingSet() {
  const isPlaying = (set) => roles.every((role) => isSlotPlaying(role, set.parts[role])) && sliderSpecs.every((spec) => set.sliders[spec.key] === sound.sliders[spec.key]);
  const set = sound.sets.find(isPlaying);

  return set ? set.name : "";
}

function playSet(name) {
  const set = sound.sets.find((each) => each.name === name);

  if (!set) return;

  for (const role of roles) {
    const presetName = set.parts[role];
    const bands = presetName ? sound.presets[role][presetName] : null;

    if (bands) sound.layers[role] = newLayer(presetName, "Saved", bands);
    else if (role === "headphone") sound.layers.headphone = newLayer("Flat", "Starter sound", []);
    else if (sound.layers[role]) sound.layers[role].on = false;
  }

  sound.sliders = { ...set.sliders };
  dropBandChoice();
  commit();
}

function listUnsavedLayers() {
  return roles.filter((role) => {
    const layer = sound.layers[role];
    const hasBands = Boolean(layer) && layer.on && layer.bands.length > 0;
    return hasBands && !(isSavedPreset(role) && !layer.isEdited);
  });
}

function splitPair(value) {
  const at = value.indexOf("|");
  return [value.slice(0, at), value.slice(at + 1)];
}

function stepBand(band, key, direction) {
  if (key === "frequency") band.frequencyHz = Math.round(clampNumber(band.frequencyHz * 2 ** (direction / 12), 20, 20_000));
  if (key === "gain") band.gainDb = clampNumber(Math.round((band.gainDb + direction * gainStepDb) * 10) / 10, ...bandGainRangeDb);
  if (key === "q") band.q = clampNumber(band.q * qStepRatio ** direction, ...bandQRange);
}

function setBandField(band, key, number) {
  if (!Number.isFinite(number)) return;
  if (key === "frequency") band.frequencyHz = clampNumber(number, 20, 20_000);
  if (key === "gain") band.gainDb = clampNumber(number, ...bandGainRangeDb);
  if (key === "q") band.q = clampNumber(number, ...bandQRange);
}

function commitBandEdit() {
  const { entry } = readSelected();

  if (entry) markEdited(entry.role);

  commit();
}


// The Mac parts start here. Power replaces the EQ main switch, so isEqOff above reads sound.isPowered.
const byId = (id) => document.getElementById(id);

const pastedNames = { headphone: "Pasted headphone", ear: "Pasted ear tuning", taste: "Pasted taste" };
const zoomItems = [["all", "All"], ["lows", "Lows"], ["mids", "Mids"], ["highs", "Highs"]];
const tabItems = [["listen", "Listen"], ["tune", "Tune"], ["library", "Library"]];
const libraryItems = [["sets", "Sets"], ["headphone", "Headphone"], ["ear", "My ear"], ["taste", "Taste"]];
const plotHeightsPx = { narrow: 170, wide: 270 };
const levelRangeDb = [-48, 0];
const menuWidthPx = 220;
const toastSeconds = 2.4;

function commit() {
  for (const view of views) paintView(view);
}

function showToast(view, text) {
  view.toast = text;
  clearTimeout(view.toastTimer);
  view.toastTimer = setTimeout(() => {
    view.toast = "";
    paintView(view);
  }, toastSeconds * 1000);
}

// Find headphone is the search field on the Headphone page of the Library tab.
function showHeadphoneSearch(view) {
  Object.assign(view, { tab: "library", libraryTab: "headphone", menu: null, focusAfterPaint: ".pn-library-search input" });
}

function readStatus() {
  if (!sound.isPowered) return "goui is off";
  if (sound.isComparing) return "A/B held, EQ off";

  return `Playing ${sound.heard}`;
}

function buildLevel() {
  const levelDb = readLevelDb();
  const [minDb, maxDb] = levelRangeDb;
  const share = ((clampNumber(levelDb, minDb, maxDb) - minDb) / (maxDb - minDb)) * 100;
  const isClipping = canClip();
  const clip = `<i class="pn-level__clip${isClipping ? " is-on" : ""}" title="${isClipping ? "This sound can clip" : "No clipping"}"></i>`;

  return `<span class="pn-level" data-level><span class="pn-level__bar"><span class="pn-level__fill" style="width:${share.toFixed(1)}%"></span></span><output class="pn-level__value">${levelDb.toFixed(1)} dB</output>${clip}</span>`;
}

function buildPower() {
  return ui.switch({ isOn: sound.isPowered, act: "power", title: "Power" });
}

function buildHold() {
  return ui.button({ variant: "hold", label: "A/B", isHeld: sound.isComparing, extra: "data-hold", title: "Hold to hear the sound with the EQ off" });
}

function buildLevelMatch() {
  return ui.chip({ variant: "tag", label: "Level match", act: "level-match", isOn: sound.isLevelMatched });
}

function buildPopover(view, key) {
  if (view.popover !== key) return "";

  const field = ui.field({ placeholder: key === "set" ? "Set name" : "Preset name", act: "save-name" });
  const save = ui.button({ variant: "primary", size: "small", label: "Save", act: "confirm-save", value: key });

  return `<span class="pn-popover" role="dialog" aria-label="Name">${field}${save}</span>`;
}

function buildSetPicker(view) {
  const playing = findPlayingSet();
  const options = sound.sets.map((set) => [set.name, set.name]);

  if (playing === "") options.unshift(["", "No Set plays now", true]);

  const select = ui.field({ kind: "select", amount: playing, act: "set", options, title: "Set" });
  const save = ui.button({ size: "small", label: "Save as Set", act: "popover", value: "set" });

  return `${select}<span class="pn-anchor">${save}${buildPopover(view, "set")}</span>`;
}

function buildOption(value, label, isSelected) {
  return `<option value="${escapeHtml(value)}"${isSelected ? " selected" : ""}>${escapeHtml(label)}</option>`;
}

// The name of a layer is a pop-up of its presets. The Listen panel ends the headphone one with Target and Find headphone.
function buildLayerSelect(role, hasTarget) {
  const layer = sound.layers[role];
  const isSaved = isSavedPreset(role) && !layer.isEdited;
  const options = [];

  if (!isSaved) options.push(buildOption("", describeLayerName(layer), true));

  for (const name of Object.keys(sound.presets[role])) options.push(buildOption(`preset|${name}`, name, isSaved && name === layer.name));

  if (role === "headphone") {
    options.push("<hr />");

    for (const starter of starterSounds) options.push(buildOption(`starter|${starter.name}`, starter.name, false));
  }
  if (role === "headphone" && hasTarget) {
    const targets = layer.autoEq ? targetSets[layer.autoEq.rig] : [];
    const choices = targets.map((target) => buildOption(`target|${target}`, target === layer.autoEq.target ? `${target} ✓` : target, false));

    if (choices.length > 0) options.push(`<optgroup label="Target">${choices.join("")}</optgroup>`);

    options.push("<hr />", buildOption("find|", "Find headphone", false));
  }

  return `<label class="ui-field ui-field--select"><span class="ui-field__prefix">${layerNames[role]}</span><select class="ui-field__control"${actAttributes({ act: "layer-pick", value: role, title: `${layerNames[role]} preset` })}>${options.join("")}</select>${iconHtml("chevron")}</label>`;
}

function buildAddLayer(role) {
  return ui.button({ size: "small", icon: "plus", label: `Add ${layerNames[role]}`, act: "add-layer", value: role });
}

function buildChainRow(role) {
  const layer = sound.layers[role];

  if (!layer) return ui.stackRow({ tone: role, name: emptyNames[role], isEmpty: true, trail: buildAddLayer(role) });

  const lead = ui.switch({ isOn: layer.on, act: "layer-on", value: role, title: layerNames[role] });

  return ui.stackRow({ tone: role, lead, name: buildLayerSelect(role, true), isOff: !layer.on });
}

function buildSliderRegion(key) {
  const [minDb, maxDb] = key === "preamp" ? preampRangeDb : sliderRangeDb;

  if (key === "preamp") {
    const auto = ui.button({ size: "small", label: "Auto", act: "auto", isOn: sound.isAutoPreamp });
    return ui.sliderRow({ label: "Preamp", amount: Math.round(readPreampDb() * 10) / 10, min: minDb, max: maxDb, step: 0.1, act: "slider", key, trail: auto });
  }

  const spec = sliderSpecs.find((each) => each.key === key);

  return ui.sliderRow({ label: spec.label, amount: sound.sliders[key], min: minDb, max: maxDb, step: 0.5, act: "slider", key });
}

function buildBandMark(index, band) {
  return `<span class="pn-mark tone-${bandKinds[band.type].tone}${band.on ? "" : " is-off"}">${index + 1}</span>`;
}

function buildTreeBand({ role, band }, index) {
  const kind = bandKinds[band.type];
  const isChosen = band === sound.selectedBand;
  const className = classList(`pn-tree__band tone-${role}`, { "is-chosen": isChosen, "is-muted": !band.on });
  const cells = [`${buildBandMark(index, band)}<span class="pn-tree__type">${kind.label}</span>`, Math.round(band.frequencyHz), kind.hasGain ? signedDb(band.gainDb) : "", kind.hasQ ? band.q.toFixed(2) : ""];
  const main = `<button type="button" class="pn-tree__main" data-act="choose" data-value="${index}"${isChosen ? ' aria-current="true"' : ""}>${cells.map((cell) => `<span class="pn-tree__cell">${cell}</span>`).join("")}</button>`;
  const on = ui.switch({ isOn: band.on, act: "band-on", value: index, title: `Band ${index + 1} on` });

  return `<div class="${className}">${main}${on}</div>`;
}

function buildTreeLayer(role, view, entries) {
  const layer = sound.layers[role];

  if (!layer) return `<div class="pn-tree__layer tone-${role} is-empty"><span class="pn-tree__name">${emptyNames[role]}</span>${buildAddLayer(role)}</div>`;

  const isOpen = !view.closed[role];
  const fold = `<button type="button" class="pn-fold${isOpen ? " is-open" : ""}" data-act="fold" data-value="${role}" aria-expanded="${isOpen}" aria-label="${layerNames[role]} bands">${iconHtml("chevron")}</button>`;
  const name = `<span class="pn-tree__role">${layerNames[role]}</span><span class="pn-tree__name">${escapeHtml(describeLayerName(layer))}</span>`;
  const trail = [];

  if (layer.isEdited) trail.push(ui.button({ size: "small", variant: "primary", label: "Save", act: "save-layer", value: role }));

  trail.push(ui.button({ size: "small", variant: "quiet", icon: "more", act: "layer-menu", value: role, title: `${layerNames[role]} menu` }));
  trail.push(ui.button({ size: "small", icon: "plus", act: "add-band", value: role, title: `Add band to ${layerNames[role]}` }));

  const head = `<div class="pn-tree__layer tone-${role}${layer.on ? "" : " is-off"}">${fold}${name}<span class="pn-anchor pn-tree__trail">${trail.join("")}${buildPopover(view, role)}</span></div>`;
  const rows = entries.map((entry, index) => (entry.role === role && isOpen ? buildTreeBand(entry, index) : ""));

  return head + rows.join("");
}

function buildTree(view) {
  const heads = ["Band", "Hz", "dB", "Q"].map((label) => `<span class="pn-tree__cell">${label}</span>`);
  const entries = listEntries();

  return `<div class="pn-tree__columns">${heads.join("")}</div>${roles.map((role) => buildTreeLayer(role, view, entries)).join("")}`;
}

function buildInspector() {
  const { index, entry } = readSelected();

  if (!entry) return "";

  const { band } = entry;
  const kind = bandKinds[band.type];
  const types = Object.keys(bandKinds).map((type) => [type, bandKinds[type].label]);
  const fields = [ui.field({ kind: "stepper", amount: Math.round(band.frequencyHz), act: "band-field", key: "frequency", unit: "Hz", steps: "band-step", stepTitles: ["Down a semitone", "Up a semitone"] })];

  if (kind.hasGain) fields.push(ui.field({ kind: "stepper", amount: band.gainDb.toFixed(1), act: "band-field", key: "gain", unit: "dB", steps: "band-step", stepTitles: ["Down 0.5 dB", "Up 0.5 dB"] }));
  if (kind.hasQ) fields.push(ui.field({ kind: "stepper", amount: band.q.toFixed(2), act: "band-field", key: "q", unit: "Q", steps: "band-step", stepTitles: ["Wider", "Narrower"] }));

  const type = ui.field({ kind: "select", amount: band.type, act: "band-type", options: types, title: "Type" });
  const solo = ui.button({ size: "small", label: "Solo", act: "solo", value: index, isOn: sound.soloBand === band });
  const remove = ui.button({ size: "small", variant: "danger", label: "Delete", act: "band-delete", value: index });

  return `<div class="pn-inspector__row">${buildBandMark(index, band)}${type}${solo}${remove}</div><div class="pn-inspector__fields">${fields.join("")}</div>`;
}

function buildLibraryRow({ label, act, value, isPlaying, menu, tone, badge = "", fold = "" }) {
  const tick = `<span class="pn-menu__tick">${isPlaying ? iconHtml("check") : ""}</span>`;
  const className = classList("pn-lib__row", { "is-playing": isPlaying, [`tone-${tone}`]: Boolean(tone), "has-bar": Boolean(tone) });
  const text = `${tick}<span class="pn-lib__name">${escapeHtml(label)}</span>${badge}`;
  const main = act ? `<button type="button" class="pn-lib__main"${actAttributes({ act, value })}>${text}</button>` : `<span class="pn-lib__main">${text}</span>`;
  const more = menu ? ui.button({ size: "small", variant: "quiet", icon: "more", act: "row-menu", value: menu, title: `${label} menu` }) : "";

  return `<div class="${className}"${menu ? ` data-menu="${escapeHtml(menu)}"` : ""}>${fold}${main}${more}</div>`;
}

function buildSetRows(view) {
  return sound.sets.flatMap((set) => {
    const isOpen = Boolean(view.openSets[set.name]);
    const fold = `<button type="button" class="pn-fold${isOpen ? " is-open" : ""}" data-act="fold-set" data-value="${escapeHtml(set.name)}" aria-expanded="${isOpen}" aria-label="${escapeHtml(set.name)} presets">${iconHtml("chevron")}</button>`;
    const rows = [buildLibraryRow({ label: set.name, act: "set-play", value: set.name, isPlaying: findPlayingSet() === set.name, menu: `set|${set.name}`, fold })];

    if (!isOpen) return rows;

    for (const role of roles) {
      const name = set.parts[role];
      const isMissing = Boolean(name) && !sound.presets[role][name];
      const badge = isMissing ? ui.badge({ label: "Missing", tone: "danger" }) : "";

      rows.push(buildLibraryRow({ label: name || emptyNames[role], tone: role, badge }));
    }

    return rows;
  });
}

function buildPresetRows(role) {
  return Object.keys(sound.presets[role]).map((name) => buildLibraryRow({ label: name, act: "library-preset", value: `${role}|${name}`, isPlaying: isSlotPlaying(role, name), menu: `${role}|${name}` }));
}

function buildStarterRows() {
  const layer = sound.layers.headphone;
  const isPlaying = (name) => layer.source === "Starter sound" && layer.name === name && !layer.isEdited;

  return starterSounds.map((starter) => buildLibraryRow({ label: starter.name, act: "library-starter", value: starter.name, isPlaying: isPlaying(starter.name) }));
}

function listMeasurements(query) {
  const words = query.toLowerCase().split(" ").filter((word) => word !== "");

  return autoEqIndex.filter((item) => words.every((word) => item.name.toLowerCase().includes(word)));
}

// The results group under each headphone name, so one measurement is one line at 360 px.
function buildMeasurementRows(query) {
  const items = listMeasurements(query);
  const { autoEq } = sound.layers.headphone;
  const rows = [];
  let lastName = "";

  if (items.length === 0) return ['<p class="pn-none">No headphone matches</p>'];

  for (const item of items) {
    const badge = item.isPick ? ui.badge({ label: "AutoEQ's pick" }) : "";

    if (item.name !== lastName) rows.push(`<h5 class="pn-lib__group">${escapeHtml(item.name)}</h5>`);

    lastName = item.name;
    rows.push(buildLibraryRow({ label: describeMeasurement(item), act: "measurement", value: item.id, isPlaying: Boolean(autoEq) && autoEq.id === item.id, badge }));
  }

  return rows;
}

function buildLibraryRows(view) {
  const page = view.libraryTab;
  let rows = [];

  if (page === "sets") rows = buildSetRows(view);
  else if (page !== "headphone") rows = buildPresetRows(page);
  else if (view.query.trim() !== "") rows = buildMeasurementRows(view.query);
  else rows = [...buildPresetRows("headphone"), '<hr class="pn-menu__rule" />', ...buildStarterRows()];

  return rows.length === 0 ? '<p class="pn-none">Nothing saved yet</p>' : rows.join("");
}

function buildMenuRows(items) {
  return items.map((item) => {
    if (item === "rule") return '<hr class="pn-menu__rule" />';

    const lead = `<span class="pn-menu__tick">${item.isTicked ? iconHtml("check") : ""}</span>`;

    return ui.listRow({ variant: "dense", name: item.label, act: item.act, value: item.value, lead, trail: item.isParent ? iconHtml("next") : "", isSelected: item.isOpen });
  }).join("");
}

function buildOverlay(view) {
  const parts = [];

  if (view.menu) parts.push(`<div class="pn-menu pn-context" role="menu" style="left:${view.menu.x}px;top:${view.menu.y}px">${buildMenuRows(view.menu.items)}</div>`);
  if (view.toast) parts.push(`<div class="pn-toast" role="status">${escapeHtml(view.toast)}</div>`);

  return parts.join("");
}

function buildMenuBar(isOpen) {
  const itemClass = classList("pn-menubar__item", { "is-open": isOpen, "is-dimmed": !sound.isPowered });

  return `<div class="pn-menubar"><span>Music</span><span>File</span><span>Edit</span><span class="${itemClass}"><img src="../icons/icon32.png" width="16" height="16" alt="goui" /></span><span class="pn-menubar__clock">Wed 09:41</span></div>`;
}

// The menu acts on the first panel of the page, the one drawn under the menu bar.
function buildMenuMock() {
  const playing = findPlayingSet();
  const items = [
    { label: sound.isPowered ? "Turn goui off" : "Turn goui on", act: "power" },
    { label: "Sets", isParent: true, isOpen: true },
    { label: "Wide panel", act: "menu-wide", isTicked: views[0].isWide },
    { label: "Find headphone", act: "menu-find" },
    { label: "Copy whole sound", act: "copy-sound" },
    "rule",
    { label: "Restart engine", act: "restart" },
    { label: "Help" },
    { label: "About goui" },
    { label: "Update" },
    "rule",
    { label: "Quit goui" },
  ];
  const sets = sound.sets.map((set) => ({ label: set.name, act: "set-play", value: set.name, isTicked: set.name === playing }));

  return `${buildMenuBar(false)}<div class="pn-menu-pair"><div class="pn-menu">${buildMenuRows(items)}</div><div class="pn-menu pn-menu--sub">${buildMenuRows(sets)}</div></div>`;
}

function buildTools(view) {
  const index = listEntries().findIndex((entry) => entry.band === sound.soloBand);
  const solo = index < 0 ? "" : ui.button({ size: "small", label: `Solo ${index + 1}`, act: "solo-end", isOn: true, title: "End Solo" });

  return `${solo}${ui.segmented({ items: zoomItems, current: view.zoom, act: "zoom", title: "Zoom" })}`;
}

function buildFoot(view) {
  const wide = ui.button({ size: "small", label: "Wide", act: "wide", isOn: view.isWide });

  return `${buildHold()}${buildLevelMatch()}${wide}`;
}

const regionBuilders = {
  "menu-bar": () => buildMenuBar(true),
  "menu-mock": buildMenuMock,
  "panel-head": () => `${buildPower()}<span class="pn-status">${readStatus()}</span>${buildLevel()}`,
  "panel-tools": buildTools,
  "panel-tabs": (view) => (view.isWide ? "" : ui.segmented({ items: tabItems, current: view.tab, act: "tab", variant: "tabs", title: "Tab" })),
  "panel-foot": buildFoot,
  "listen-set": buildSetPicker,
  "listen-chain": () => `<div class="ui-stack ui-stack--chain">${roles.map(buildChainRow).join("")}</div>`,
  "slider-bass": () => buildSliderRegion("bass"),
  "slider-vocals": () => buildSliderRegion("vocals"),
  "slider-treble": () => buildSliderRegion("treble"),
  "slider-preamp": () => buildSliderRegion("preamp"),
  "tune-inspector": buildInspector,
  "tune-tree": buildTree,
  "library-tabs": (view) => ui.segmented({ items: libraryItems, current: view.libraryTab, act: "library-tab", variant: "pages", title: "Library page" }),
  "library-search": (view) => (view.libraryTab === "headphone" ? ui.field({ kind: "search", amount: view.query, placeholder: "Find headphone", act: "library-query" }) : ""),
  "library-rows": buildLibraryRows,
  overlay: buildOverlay,
};

// Every view paints from the one sound. A field you are typing in keeps its value until you leave it.
const views = [];
const sliderRegions = ["slider-bass", "slider-vocals", "slider-treble", "slider-preamp"];

function buildRegions(names) {
  return names.map((name) => (name.endsWith("-plot") ? `<div class="ui-plot" data-region="${name}"></div>` : `<div class="pn-region pn-${name}" data-region="${name}"></div>`)).join("");
}

// A pane is a tab in the narrow panel and a column in the wide one. Its title shows only as a column.
function buildPane([name, title], regions) {
  return `<section class="pn-pane" data-pane="${name}"><h4 class="pn-pane__title">${title}</h4>${regions}</section>`;
}

const paneRegions = [
  `${buildRegions(["listen-set", "listen-chain"])}<div class="pn-sliders">${buildRegions(sliderRegions)}</div>`,
  buildRegions(["tune-tree", "tune-inspector"]),
  buildRegions(["library-tabs", "library-search", "library-rows"]),
];
const panel = `<div class="pn-panel mat-glass">${buildRegions(["panel-head", "panel-plot", "panel-tools", "panel-tabs"])}<div class="pn-panes">${tabItems.map((item, index) => buildPane(item, paneRegions[index])).join("")}</div>${buildRegions(["panel-foot", "overlay"])}</div>`;

const skeletons = {
  panel,
  hero: buildRegions(["menu-bar"]) + panel,
  menu: buildRegions(["menu-mock", "overlay"]),
};

function isTypingIn(region) {
  const active = document.activeElement;
  return region.contains(active) && active.matches("input, textarea");
}

// A press on a button ends typing, so the region that held the field paints again.
function leaveField(view) {
  const active = document.activeElement;

  if (view.host.contains(active) && active.matches("input, textarea")) active.blur();
}

// The chosen band box takes room from the band table, so the table scrolls the chosen row back into view.
function showChosenRow(view) {
  const tree = view.host.querySelector(".pn-tune-tree");

  if (!tree || tree.clientHeight === 0 || view.shownBand === sound.selectedBand) return;

  const row = tree.querySelector(".pn-tree__band.is-chosen");

  view.shownBand = sound.selectedBand;

  if (row) tree.scrollTop = clampNumber(tree.scrollTop, row.offsetTop + row.offsetHeight - tree.clientHeight, row.offsetTop);
}

function paintView(view) {
  const { host } = view;
  const split = host.closest(".doc-split");

  host.classList.toggle("is-wide", view.isWide);

  if (split) split.classList.toggle("is-widened", view.isWide);

  for (const pane of host.querySelectorAll("[data-pane]")) pane.hidden = !view.isWide && pane.dataset.pane !== view.tab;

  for (const region of host.querySelectorAll("[data-region]")) {
    const name = region.dataset.region;

    if (name.endsWith("-plot")) {
      renderPlot(region, view);
      continue;
    }
    if (isTypingIn(region)) continue;

    const html = regionBuilders[name](view);

    region.hidden = html === "";
    region.innerHTML = html;
  }

  showChosenRow(view);

  const field = view.focusAfterPaint ? host.querySelector(view.focusAfterPaint) : null;

  view.focusAfterPaint = "";

  if (field) field.focus();
}

// A menu is placed inside the box that holds the overlay: the panel, or the frame of the menu mock.
function openMenu(view, clientX, clientY, items) {
  const bounds = view.host.querySelector(".pn-overlay").parentElement.getBoundingClientRect();

  view.menu = { x: clampNumber(clientX - bounds.left, 4, bounds.width - menuWidthPx - 4), y: Math.max(clientY - bounds.top, 4), items };
}

function listRowMenu(key) {
  const [kind, name] = splitPair(key);

  return [kind === "set" ? { label: "Delete", act: "delete-set", value: name } : { label: "Delete", act: "delete-preset", value: key }];
}

function listPointMenu(index) {
  const { band } = listEntries()[index];

  return [
    { label: "Solo", act: "solo", value: index, isTicked: sound.soloBand === band },
    { label: "On", act: "band-on", value: index, isTicked: band.on },
    { label: "Type", act: "menu-types", value: index, isParent: true },
    "rule",
    { label: "Delete", act: "band-delete", value: index },
  ];
}

function listTypeMenu(index) {
  const { band } = listEntries()[index];

  return Object.keys(bandKinds).map((type) => ({ label: bandKinds[type].label, act: "band-type-pick", value: `${index}|${type}`, isTicked: band.type === type }));
}

function listLayerMenu(role) {
  const items = [
    { label: "Save as new", act: "popover", value: role },
    { label: "Paste AutoEQ text", act: "paste", value: role },
    { label: "Copy AutoEQ text", act: "copy", value: role },
    { label: "Import file", act: "import-file", value: role },
  ];

  if (role === "ear") items.push("rule", { label: "Measure my ear", act: "measure" });

  return items;
}

function saveLayerPreset(role, name) {
  const layer = sound.layers[role];

  sound.presets[role][name] = cloneBands(layer.bands);
  Object.assign(layer, { name, source: "Saved", isEdited: false, autoEq: undefined });
}

// A Set points at presets by name, so a layer with unsaved bands is saved under its own name first.
function saveSet(name) {
  const parts = {};

  for (const role of listUnsavedLayers()) saveLayerPreset(role, sound.layers[role].name);

  for (const role of roles) {
    const layer = sound.layers[role];
    const isPlaying = Boolean(layer) && layer.on && layer.bands.length > 0;

    parts[role] = isPlaying ? layer.name : null;
  }

  const set = { name, parts, sliders: { ...sound.sliders } };
  const index = sound.sets.findIndex((each) => each.name === name);

  if (index < 0) sound.sets.push(set);
  else sound.sets[index] = set;
}

function applyLayerText(view, role, text, name, source) {
  const bands = cloneBands(parseAutoEqText(text)).filter((band) => Number.isFinite(band.frequencyHz));

  if (bands.length === 0) {
    showToast(view, "No AutoEQ bands in that text");
    commit();
    return;
  }

  showToast(view, `Applied ${describeBandCount(bands)}`);
  replaceLayer(role, name, source, bands);
}

async function pasteLayerText(view, role) {
  let text = "";

  try {
    text = await navigator.clipboard.readText();
  } catch {
    text = "";
  }

  applyLayerText(view, role, text, pastedNames[role], "Pasted");
}

// The app opens NSOpenPanel here. The page asks the browser for a file instead.
function importLayerFile(view, role) {
  const input = document.createElement("input");

  input.type = "file";
  input.addEventListener("change", async () => {
    const [file] = input.files;

    if (!file) return;

    const dot = file.name.lastIndexOf(".");

    applyLayerText(view, role, await file.text(), dot > 0 ? file.name.slice(0, dot) : file.name, "From a file");
  });
  input.click();
}

function deleteBand(index) {
  const { role, band } = listEntries()[index];
  const { bands } = sound.layers[role];

  bands.splice(bands.indexOf(band), 1);

  if (sound.selectedBand === band) sound.selectedBand = null;
  if (sound.soloBand === band) sound.soloBand = null;

  markEdited(role);
}

function addLayer(role) {
  const [name] = Object.keys(sound.presets[role]);

  if (name) sound.layers[role] = newLayer(name, "Saved", sound.presets[role][name]);
  else sound.layers[role] = newLayer(role === "ear" ? "My ear tuning" : "My taste", "Your bands", []);
}

const clickActions = {
  power() {
    sound.isPowered = !sound.isPowered;
  },
  "set-play"(name, view) {
    showToast(view, `Applied ${name}`);
    playSet(name);
  },
  popover(key, view) {
    view.popover = view.popover === key ? "" : key;
    view.focusAfterPaint = ".pn-popover input";
  },
  "confirm-save"(key, view) {
    const name = view.host.querySelector(".pn-popover input").value.trim();

    if (name === "") return;

    view.popover = "";
    showToast(view, `Saved ${name}`);

    if (key === "set") saveSet(name);
    else saveLayerPreset(key, name);
  },
  "save-layer"(role, view) {
    const { name } = sound.layers[role];

    if (!isSavedPreset(role)) {
      clickActions.popover(role, view);
      return;
    }

    saveLayerPreset(role, name);
    showToast(view, `Updated ${name}`);
  },
  "layer-on"(role) {
    sound.layers[role].on = !sound.layers[role].on;
  },
  "add-layer": addLayer,
  "add-band"(role) {
    addBand(role, 1000, 0);
  },
  auto() {
    sound.preampDb = Math.round(readPreampDb() * 10) / 10;
    sound.isAutoPreamp = !sound.isAutoPreamp;
  },
  "level-match"() {
    sound.isLevelMatched = !sound.isLevelMatched;
  },
  tab(value, view) {
    view.tab = value;
  },
  "library-tab"(value, view) {
    view.libraryTab = value;
  },
  wide(value, view) {
    view.isWide = !view.isWide;
  },
  "menu-wide"() {
    views[0].isWide = !views[0].isWide;
    views[0].host.scrollIntoView({ block: "center" });
  },
  "menu-find"() {
    showHeadphoneSearch(views[0]);
    views[0].host.scrollIntoView({ block: "center" });
  },
  "copy-sound"(value, view) {
    navigator.clipboard.writeText(toAutoEqText(readPreampDb(), listPlayedBands())).catch(() => {});
    showToast(view, "Copied");
  },
  "row-menu"(key, view, target) {
    const box = target.getBoundingClientRect();

    openMenu(view, box.right - menuWidthPx, box.bottom + 2, listRowMenu(key));
  },
  measurement(id, view) {
    const item = autoEqIndex.find((each) => each.id === id);

    showToast(view, `Applied ${item.name}`);
    loadAutoEq(item);
  },
  zoom(value, view) {
    view.zoom = value;
  },
  fold(key, view) {
    view.closed[key] = !view.closed[key];
  },
  "fold-set"(name, view) {
    view.openSets[name] = !view.openSets[name];
  },
  // A second press on the chosen row drops the choice, which is what Escape did in a window with keys.
  choose(index) {
    const { band } = listEntries()[index];

    sound.selectedBand = sound.selectedBand === band ? null : band;
  },
  solo(index) {
    const { band } = listEntries()[index];

    sound.soloBand = sound.soloBand === band ? null : band;
    sound.selectedBand = band;
  },
  "solo-end"() {
    sound.soloBand = null;
  },
  "band-on"(index) {
    const { role, band } = listEntries()[index];

    band.on = !band.on;
    markEdited(role);
  },
  "band-delete"(index) {
    deleteBand(Number(index));
  },
  "band-step"(value) {
    const [key, direction] = value.split(":");
    const { entry } = readSelected();

    if (!entry) return;

    stepBand(entry.band, key, Number(direction));
    markEdited(entry.role);
  },
  "layer-menu"(role, view, target) {
    const bounds = target.getBoundingClientRect();

    openMenu(view, bounds.right - menuWidthPx, bounds.bottom + 4, listLayerMenu(role));
  },
  "menu-types"(index, view) {
    view.menu.items = listTypeMenu(index);
  },
  "band-type-pick"(value) {
    const [index, type] = splitPair(value);
    const { role, band } = listEntries()[index];

    band.type = type;
    markEdited(role);
  },
  paste(role, view) {
    pasteLayerText(view, role);
  },
  copy(role, view) {
    navigator.clipboard.writeText(toAutoEqText(0, sound.layers[role].bands)).catch(() => {});
    showToast(view, "Copied");
  },
  "import-file"(role, view) {
    importLayerFile(view, role);
  },
  measure(value, view) {
    if (sound.layers.ear) sound.layers.ear.on = false;

    showToast(view, "My ear is off for the test");
  },
  "delete-set"(name, view) {
    sound.sets = sound.sets.filter((set) => set.name !== name);
    showToast(view, `Deleted ${name}`);
  },
  "delete-preset"(value, view) {
    const [role, name] = splitPair(value);

    delete sound.presets[role][name];
    showToast(view, `Deleted ${name}`);
  },
  restart(value, view) {
    showToast(view, "Engine restarted");
  },
  "library-preset"(value, view) {
    const [role, name] = splitPair(value);

    showToast(view, `Applied ${name}`);
    replaceLayer(role, name, "Saved", sound.presets[role][name]);
  },
  "library-starter"(name, view) {
    const starter = starterSounds.find((each) => each.name === name);

    showToast(view, `Applied ${name}`);
    replaceLayer("headphone", name, "Starter sound", starter.bands);
  },
};

const inputActions = {
  // The slider you drag is never painted again while you hold it, so its fill and number are set here.
  slider(target) {
    const key = target.dataset.value;
    const valueDb = Number(target.value);
    const min = Number(target.min);
    const max = Number(target.max);
    const share = (number) => ((number - min) / (max - min)) * 100;

    if (key === "preamp") {
      Object.assign(sound, { preampDb: valueDb, isAutoPreamp: false });
      target.parentElement.querySelector("[data-act='auto']").classList.remove("is-on");
    } else {
      sound.sliders[key] = valueDb;
    }

    target.setAttribute("style", readSliderFill(share(0), share(valueDb)));
    target.nextElementSibling.textContent = `${signedDb(valueDb)} dB`;
  },
  "library-query"(target, view) {
    view.query = target.value;
  },
};

const layerPicks = {
  preset(role, name) {
    replaceLayer(role, name, "Saved", sound.presets[role][name]);
  },
  starter(role, name) {
    replaceLayer("headphone", name, "Starter sound", starterSounds.find((each) => each.name === name).bands);
  },
  target(role, name) {
    loadAutoEq(autoEqIndex.find((item) => item.id === sound.layers.headphone.autoEq.id), name);
  },
};

const changeActions = {
  set(target, view) {
    showToast(view, `Applied ${target.value}`);
    playSet(target.value);
  },
  "layer-pick"(target, view) {
    const [kind, name] = splitPair(target.value);

    if (kind === "find") showHeadphoneSearch(view);
    if (!layerPicks[kind]) return;

    showToast(view, `Applied ${name}`);
    layerPicks[kind](target.dataset.value, name);
  },
  "band-field"(target) {
    const { entry } = readSelected();

    if (!entry) return;

    setBandField(entry.band, target.dataset.value, Number(target.value));
    markEdited(entry.role);
  },
  "band-type"(target) {
    const { entry } = readSelected();

    if (!entry) return;

    entry.band.type = target.value;
    markEdited(entry.role);
  },
};

// The panel takes keys only inside a text field you clicked. Enter confirms the field and Escape closes it.
function pressKey(view, event) {
  const enterTargets = { "save-name": "[data-act='confirm-save']", "library-query": "[data-act='measurement']" };
  const { act } = event.target.dataset;
  const enterTarget = event.key === "Enter" && enterTargets[act] ? view.host.querySelector(enterTargets[act]) : null;

  if (enterTarget) enterTarget.click();
  if (event.key !== "Escape" || !event.target.matches("input")) return;

  leaveField(view);
  Object.assign(view, { menu: null, popover: "" });
  commit();
}

function wireView(view) {
  const { host } = view;

  host.addEventListener("click", (event) => {
    const target = event.target.closest("[data-act]");
    const isField = Boolean(target) && target.matches("input, select, textarea");

    if (isField || (target && target.disabled)) return;

    const { act, value } = target ? target.dataset : {};

    if (target) leaveField(view);
    if (act !== "menu-types") view.menu = null;
    if (!event.target.closest(".pn-anchor, .pn-context")) view.popover = "";
    if (clickActions[act]) clickActions[act](value, view, target);

    commit();
  });
  host.addEventListener("input", (event) => {
    const action = inputActions[event.target.dataset.act];

    if (!action) return;

    action(event.target, view);
    commit();
  });
  host.addEventListener("change", (event) => {
    const action = changeActions[event.target.dataset.act];

    if (!action) return;

    action(event.target, view);
    commit();
  });
  host.addEventListener("keydown", (event) => pressKey(view, event));
  host.addEventListener("contextmenu", (event) => {
    const row = event.target.closest("[data-menu]");

    if (!row) return;

    event.preventDefault();

    openMenu(view, event.clientX, event.clientY, listRowMenu(row.dataset.menu));
    paintView(view);
  });
  // A field you leave shows the value the sound holds, unless the press moved to another part of this view.
  host.addEventListener("focusout", (event) => {
    if (!host.contains(event.relatedTarget)) requestAnimationFrame(() => paintView(view));
  });
}

function mountView(host, { form = "panel", tab = "listen", isWide = false }) {
  const view = { host, form, tab, isWide, libraryTab: "sets", query: "", zoom: "all", popover: "", menu: null, toast: "", closed: {}, openSets: { "AKG commute": true }, isNudged: false, focusAfterPaint: "", shownBand: null };

  host.innerHTML = skeletons[form];
  host.classList.add("pn-frame--mac", `pn-frame--${form}`);
  wireView(view);

  for (const plotHost of host.querySelectorAll(".ui-plot")) wirePlot(plotHost, view);

  views.push(view);
  paintView(view);
}

// A/B is a held button. The press turns the EQ off and any release anywhere turns it back on.
function setComparing(isOn) {
  if (sound.isComparing === isOn) return;

  sound.isComparing = isOn;
  commit();
}

document.addEventListener("pointerdown", (event) => {
  if (event.target.closest("[data-hold]")) setComparing(true);
});
document.addEventListener("keydown", (event) => {
  const hold = event.target.closest && event.target.closest("[data-hold]");
  const isHoldKey = event.key === " " || event.key === "Enter";

  if (hold && isHoldKey && !event.repeat) {
    event.preventDefault();
    setComparing(true);
  }
});

for (const type of ["pointerup", "pointercancel", "blur", "keyup"]) window.addEventListener(type, () => setComparing(false));

// The plot. Frequency always runs across, since the Mac has no tall view.
let plotCount = 0;

function readPlotOptions(view) {
  return { zoom: view.zoom, height: view.isWide ? plotHeightsPx.wide : plotHeightsPx.narrow, hasPoints: true };
}

function measurePlot(host, options) {
  const width = host.clientWidth > 0 ? host.clientWidth : 336;
  const left = 30;
  const top = 8;

  return { width, height: options.height, left, top, plotWidth: width - left - 8, plotHeight: options.height - top - 18, zoom: options.zoom };
}

function plotRatio(frame, frequencyHz) {
  const [lowHz, highHz] = zooms[frame.zoom];
  return Math.log(frequencyHz / lowHz) / Math.log(highHz / lowHz);
}

function plotFrequency(frame, ratio) {
  const [lowHz, highHz] = zooms[frame.zoom];
  return clampNumber(lowHz * (highHz / lowHz) ** ratio, 20, 20_000);
}

function plotPlace(frame, frequencyHz, gainDb) {
  const along = plotRatio(frame, frequencyHz);
  const across = (clampNumber(gainDb, -rangeDb, rangeDb) + rangeDb) / (2 * rangeDb);

  return { x: frame.left + along * frame.plotWidth, y: frame.top + (1 - across) * frame.plotHeight };
}

function plotRead(frame, x, y) {
  const along = (x - frame.left) / frame.plotWidth;
  const across = 1 - (y - frame.top) / frame.plotHeight;

  return { frequencyHz: plotFrequency(frame, along), gainDb: clampNumber(across * 2 * rangeDb - rangeDb, -rangeDb, rangeDb) };
}

function plotTrace(frame, valueAt) {
  const points = [];

  for (let index = 0; index <= 120; index += 1) {
    const frequencyHz = plotFrequency(frame, index / 120);
    const point = plotPlace(frame, frequencyHz, valueAt(frequencyHz));
    points.push(`${point.x.toFixed(1)},${point.y.toFixed(1)}`);
  }

  return points;
}

function svgLine(from, to, className) {
  return `<line class="${className}" x1="${from.x}" y1="${from.y}" x2="${to.x}" y2="${to.y}"/>`;
}

function svgText(point, content, className, anchor) {
  return `<text class="${className}" x="${point.x}" y="${point.y}" text-anchor="${anchor}">${content}</text>`;
}

function drawPlotRegions(frame) {
  return regions.map((region, index) => {
    const start = plotPlace(frame, Math.max(region.lowHz, zooms[frame.zoom][0]), rangeDb);
    const end = plotPlace(frame, Math.min(region.highHz, zooms[frame.zoom][1]), -rangeDb);
    const length = end.x - start.x;

    if (length <= 0) return "";

    const rect = `<rect class="${index % 2 ? "plot-region is-alternate" : "plot-region"}" x="${start.x}" y="${frame.top}" width="${length}" height="${frame.plotHeight}"/>`;

    if (length < 44) return rect;

    return rect + svgText({ x: start.x + length / 2, y: frame.top + frame.plotHeight - 5 }, region.name, "plot-region-label", "middle");
  }).join("");
}

function drawPlotGrid(frame) {
  const parts = [];
  let lastLabelAt = -Infinity;

  for (const frequencyHz of ticksHz) {
    const ratio = plotRatio(frame, frequencyHz);

    if (ratio < -0.001 || ratio > 1.001) continue;

    const low = plotPlace(frame, frequencyHz, -rangeDb);
    const high = plotPlace(frame, frequencyHz, rangeDb);

    parts.push(svgLine(low, high, majorTicksHz.includes(frequencyHz) ? "plot-grid is-major" : "plot-grid"));

    if (low.x - lastLabelAt < 26) continue;

    lastLabelAt = low.x;
    parts.push(svgText({ x: low.x, y: frame.height - 5 }, hzLabel(frequencyHz), "plot-label", "middle"));
  }

  for (const gainDb of [-12, -6, 0, 6, 12]) {
    const from = plotPlace(frame, zooms[frame.zoom][0], gainDb);
    const to = plotPlace(frame, zooms[frame.zoom][1], gainDb);

    parts.push(svgLine(from, to, gainDb === 0 ? "plot-grid is-zero" : "plot-grid"));
    parts.push(svgText({ x: 4, y: from.y + 3 }, gainDb > 0 ? `+${gainDb}` : `${gainDb}`, "plot-label", "start"));
  }

  return parts.join("");
}

function drawPlotSpectrum(frame) {
  const points = [];

  for (let index = 0; index <= 90; index += 1) {
    const level = (spectrumDb(plotFrequency(frame, index / 90)) + 90) / 80;
    points.push(`${frame.left + (index / 90) * frame.plotWidth},${frame.top + frame.plotHeight * (1 - level * 0.8)}`);
  }

  const floor = [`${frame.left + frame.plotWidth},${frame.top + frame.plotHeight}`, `${frame.left},${frame.top + frame.plotHeight}`];

  return `<polygon class="plot-spectrum" points="${[...points, ...floor].join(" ")}"/>`;
}

function drawPlotLevels(frame, bands) {
  if (bands.length === 0) return "";

  const start = plotPlace(frame, zooms[frame.zoom][0], 0);
  const end = plotPlace(frame, zooms[frame.zoom][1], 0);
  const area = (pick, className) => `<polygon class="${className}" points="${start.x},${start.y} ${plotTrace(frame, (frequencyHz) => pick(sumDb(bands, frequencyHz), 0)).join(" ")} ${end.x},${end.y}"/>`;

  return area(Math.max, "plot-louder") + area(Math.min, "plot-quieter");
}

function drawPlotLayers(frame) {
  if (isEqOff() || sound.soloBand) return "";

  return roles.filter((role) => sound.layers[role] && sound.layers[role].on).map((role) => {
    const bands = sound.layers[role].bands.filter((band) => band.on);
    return `<polyline class="plot-layer tone-${role}" points="${plotTrace(frame, (frequencyHz) => sumDb(bands, frequencyHz)).join(" ")}"/>`;
  }).join("");
}

function drawPlotSelected(frame, plot) {
  const { entry } = readSelected();

  plot.handles = [];

  if (!entry || !plot.options.hasPoints) return "";

  const band = toCurveBand(entry.band);
  const kind = bandKinds[band.type];
  const start = plotPlace(frame, zooms[frame.zoom][0], 0);
  const end = plotPlace(frame, zooms[frame.zoom][1], 0);
  const parts = [`<polygon class="plot-band-area tone-${kind.tone}" points="${start.x},${start.y} ${plotTrace(frame, (frequencyHz) => bandDb(band, frequencyHz)).join(" ")} ${end.x},${end.y}"/>`];

  if (!kind.hasQ) return parts.join("");

  const halfOctaves = octavesFromQ(band.q) / 2;

  for (const side of [-1, 1]) {
    const frequencyHz = band.frequencyHz * 2 ** (side * halfOctaves);
    const handle = plotPlace(frame, frequencyHz, bandDb(band, frequencyHz));

    parts.push(svgLine(plotPlace(frame, frequencyHz, -rangeDb), plotPlace(frame, frequencyHz, rangeDb), `plot-q-line tone-${kind.tone}`));
    parts.push(`<rect class="plot-q-handle tone-${kind.tone}" x="${handle.x - 5}" y="${handle.y - 5}" width="10" height="10" rx="2"/>`);
    plot.handles.push(handle);
  }

  return parts.join("");
}

function describeFrequency(frequencyHz) {
  return frequencyHz >= 1000 ? `${Math.round(frequencyHz / 100) / 10} kHz` : `${Math.round(frequencyHz)} Hz`;
}

// Each point is a 16 px disc. VoiceOver reads it as a gain slider, which the app gives through a11y_rect.
function drawPlotPoints(frame, plot) {
  plot.nodes = [];

  if (!plot.options.hasPoints) return "";

  const isDragging = Boolean(plot.drag) && plot.drag.isMoving;
  const [minDb, maxDb] = bandGainRangeDb;

  return listEntries().map(({ role, band }, index) => {
    const kind = bandKinds[band.type];
    const gainDb = kind.hasGain ? band.gainDb : 0;
    const { x, y } = plotPlace(frame, band.frequencyHz, gainDb);
    const isChosen = band === sound.selectedBand;
    const className = classList(`plot-disc tone-${kind.tone}`, { "is-chosen": isChosen, "is-faded": isDragging && !isChosen });
    const chosen = isChosen ? `<circle class="plot-chosen" cx="${x}" cy="${y}" r="11.5"/>` : "";
    const label = `Band ${index + 1}, ${kind.label}, ${describeFrequency(band.frequencyHz)}`;
    const discs = `<circle class="plot-point${band.on ? "" : " is-off"}" cx="${x}" cy="${y}" r="8"/><circle class="plot-ring tone-${role}" cx="${x}" cy="${y}" r="8"/>`;

    plot.nodes.push({ index, x, y });

    return `<g class="${className}" role="slider" aria-label="${label}" aria-valuemin="${minDb}" aria-valuemax="${maxDb}" aria-valuenow="${gainDb}" aria-valuetext="${signedDb(gainDb)} dB">${chosen}${discs}${svgText({ x, y: y + 3.5 }, index + 1, "plot-number", "middle")}</g>`;
  }).join("");
}

// The readout follows the point while a drag or a scroll moves it.
function drawPlotReadout(frame, plot, view) {
  const { entry } = readSelected();
  const isMoving = (Boolean(plot.drag) && plot.drag.isMoving) || view.isNudged;

  if (!entry || !plot.options.hasPoints || !isMoving) return "";

  const { band } = entry;
  const kind = bandKinds[band.type];
  const point = plotPlace(frame, band.frequencyHz, kind.hasGain ? band.gainDb : 0);
  const content = `${hzLabel(band.frequencyHz)} Hz${kind.hasGain ? `  ${signedDb(band.gainDb)} dB` : ""}${kind.hasQ ? `  Q ${band.q.toFixed(2)}` : ""}`;
  const width = content.length * 5.8 + 14;
  const x = clampNumber(point.x - width / 2, 2, frame.width - width - 2);
  const y = point.y > frame.top + 36 ? point.y - 36 : point.y + 19;

  return `<rect class="plot-pill tone-${kind.tone}" x="${x}" y="${y}" width="${width}" height="17" rx="8.5"/>${svgText({ x: x + width / 2, y: y + 12 }, content, "plot-pill-text", "middle")}`;
}

function renderPlot(host, view) {
  const options = readPlotOptions(view);
  const plot = host.plot || (host.plot = { drag: null, nodes: [], handles: [], clipId: `plot-clip-${(plotCount += 1)}` });

  plot.options = options;

  const frame = measurePlot(host, options);
  const bands = listHeardBands();
  const curve = `<polyline class="plot-curve${isEqOff() ? " is-off" : ""}" points="${plotTrace(frame, (frequencyHz) => sumDb(bands, frequencyHz)).join(" ")}"/>`;
  const clipped = `${drawPlotSpectrum(frame)}${drawPlotLevels(frame, bands)}${drawPlotSelected(frame, plot)}${drawPlotLayers(frame)}${curve}`;
  const defs = `<defs><clipPath id="${plot.clipId}"><rect x="${frame.left}" y="${frame.top}" width="${frame.plotWidth}" height="${frame.plotHeight}"/></clipPath></defs>`;

  plot.frame = frame;
  host.classList.toggle("is-interactive", options.hasPoints);
  host.innerHTML = `<svg class="ui-plot__svg" viewBox="0 0 ${frame.width} ${frame.height}" height="${frame.height}" role="${options.hasPoints ? "group" : "img"}" aria-label="The EQ curve">${defs}${drawPlotRegions(frame)}${drawPlotGrid(frame)}<g clip-path="url(#${plot.clipId})">${clipped}</g>${drawPlotPoints(frame, plot)}${drawPlotReadout(frame, plot, view)}</svg>`;
}

function readPlotPointer(host, event) {
  const bounds = host.getBoundingClientRect();
  const { frame } = host.plot;

  return { x: (event.clientX - bounds.left) * (frame.width / bounds.width), y: (event.clientY - bounds.top) * (frame.height / bounds.height) };
}

function hitPlot(plot, point) {
  const isNear = (item, radiusPx) => Math.hypot(item.x - point.x, item.y - point.y) < radiusPx;

  if (plot.handles.some((handle) => isNear(handle, 12))) return { kind: "width", index: readSelected().index };

  const node = [...plot.nodes].reverse().find((item) => isNear(item, 14));

  return node ? { kind: "move", index: node.index } : null;
}

function dragBand(plot, band, point, isFine) {
  const { frame, drag } = plot;
  const kind = bandKinds[band.type];

  if (drag.kind === "width") {
    if (!kind.hasQ) return;
    const reading = plotRead(frame, point.x, point.y);
    band.q = clampNumber(qFromOctaves(Math.max(2 * Math.abs(Math.log2(reading.frequencyHz / band.frequencyHz)), 0.05)), ...bandQRange);
    return;
  }

  const scale = isFine ? 0.25 : 1;
  const start = plotPlace(frame, drag.startHz, drag.startDb);
  const target = plotRead(frame, start.x + (point.x - drag.startX) * scale, start.y + (point.y - drag.startY) * scale);

  band.frequencyHz = Math.round(target.frequencyHz);

  if (kind.hasGain) band.gainDb = Math.round(target.gainDb * 10) / 10;
}

function endPlotDrag(host) {
  const { drag } = host.plot;

  host.plot.drag = null;

  if (drag && drag.isSoloHeld) sound.soloBand = null;

  commit();
}

function wirePlot(host, view) {
  host.addEventListener("pointerdown", (event) => {
    const point = readPlotPointer(host, event);
    const target = hitPlot(host.plot, point);

    Object.assign(view, { menu: null, isNudged: false });

    if (!target || event.button !== 0) return;

    const { band } = listEntries()[target.index];
    const startDb = bandKinds[band.type].hasGain ? band.gainDb : 0;
    // thor gives the modifier keys with the press and not with each move, so Shift and Option are read here.
    const isSoloHeld = event.altKey && target.kind === "move";

    if (isSoloHeld) sound.soloBand = band;

    sound.selectedBand = band;
    host.plot.drag = { ...target, startX: point.x, startY: point.y, startHz: band.frequencyHz, startDb, isMoving: target.kind === "width", isSoloHeld, isFine: event.shiftKey };
    host.setPointerCapture(event.pointerId);
    commit();
  });
  host.addEventListener("pointermove", (event) => {
    const { plot } = host;

    if (!plot || !plot.drag) return;

    const point = readPlotPointer(host, event);
    const entry = listEntries()[plot.drag.index];
    const movedPx = Math.hypot(point.x - plot.drag.startX, point.y - plot.drag.startY);

    if (!entry || (!plot.drag.isMoving && movedPx < dragStartPx)) return;

    plot.drag.isMoving = true;
    dragBand(plot, entry.band, point, plot.drag.isFine);
    markEdited(entry.role);
    commit();
  });

  for (const type of ["pointerup", "pointercancel"]) host.addEventListener(type, () => endPlotDrag(host));

  // mousedown holds the press count, so a repaint between the two presses cannot lose the double click.
  host.addEventListener("mousedown", (event) => {
    const point = readPlotPointer(host, event);

    if (event.detail !== 2 || hitPlot(host.plot, point)) return;

    const reading = plotRead(host.plot.frame, point.x, point.y);
    const { entry } = readSelected();

    addBand(entry ? entry.role : "headphone", reading.frequencyHz, reading.gainDb);
  });
  host.addEventListener("wheel", (event) => {
    const target = hitPlot(host.plot, readPlotPointer(host, event));
    const entry = target && listEntries()[target.index];

    if (!entry || !bandKinds[entry.band.type].hasQ) return;

    event.preventDefault();
    entry.band.q = clampNumber(entry.band.q * qStepRatio ** (event.deltaY < 0 ? 1 : -1), ...bandQRange);
    sound.selectedBand = entry.band;
    view.isNudged = true;
    markEdited(entry.role);
    commit();
  }, { passive: false });
  host.addEventListener("contextmenu", (event) => {
    const target = hitPlot(host.plot, readPlotPointer(host, event));

    event.preventDefault();
    host.plot.drag = null;

    if (!target) return;

    sound.selectedBand = listEntries()[target.index].band;
    openMenu(view, event.clientX, event.clientY, listPointMenu(target.index));
    commit();
  });
}

// The page reads each value from its own stylesheet, so this list never holds a colour of its own.
const tokenGroups = [
  ["Glass", "The sheet, its flat fallback, a menu, the top edge and the veil under the graph.", ["--glass-tint", "--glass-flat", "--glass-sheet", "--glass-edge", "--glass-veil"]],
  ["Control tints and lines", "White at a low alpha, as kit draws a control at rest, chosen, under the pointer and pressed.", ["--tint-rest", "--tint-selected", "--tint-hover", "--tint-press", "--tint-track", "--line-1", "--line-2"]],
  ["Text", "Three steps, from a name to a unit.", ["--text-1", "--text-2", "--text-3"]],
  ["Accent and state", "The accent is the Mac's own. This blue stands in for it. Acid marks the played curve only.", ["--accent", "--curve", "--danger"]],
  ["Band type", "A point, its mark in the table and its area on the graph.", ["--type-peak", "--type-shelf", "--type-cut"]],
  ["Layer", "The bar on a row, the ring on a point and the dashed layer curve.", ["--layer-headphone", "--layer-ear", "--layer-taste"]],
  ["Graph fills", "Louder, quieter and the spectrum. The veil under them keeps their hue.", ["--level-louder", "--level-quieter", "--spectrum"]],
];

function renderTokens() {
  const style = getComputedStyle(byId("token-palette"));
  const buildToken = (name) => `<div class="doc-token"><span class="doc-token__fill" style="background:var(${name})"></span><code>${name}</code><small>${escapeHtml(style.getPropertyValue(name).trim())}</small></div>`;

  byId("token-palette").innerHTML = tokenGroups.map(([title, text, names]) => `<div class="doc-token-group"><h4>${title}</h4><p>${text}</p>${names.map(buildToken).join("")}</div>`).join("");
}

renderTokens();

const mounts = [
  ["panel-hero", { form: "hero" }],
  ["panel-listen", {}],
  ["panel-tune", { tab: "tune" }],
  ["panel-library", { tab: "library" }],
  ["panel-wide", { isWide: true }],
  ["menu-open", { form: "menu" }],
];

for (const [id, options] of mounts) mountView(byId(id), options);

// The spectrum and the level are fake. This timer moves them, and it skips a plot that a drag holds.
setInterval(() => {
  tickCount += 1;

  for (const view of views) {
    for (const host of view.host.querySelectorAll(".ui-plot")) if (!host.plot.drag) renderPlot(host, view);
  }

  for (const level of document.querySelectorAll("[data-level]")) level.outerHTML = buildLevel();
}, 200);

window.addEventListener("resize", commit);

// The Mac shows a scroller only while its content moves. This marks one for 800 ms after each scroll.
document.addEventListener(
  "scroll",
  (event) => {
    const scroller = event.target;

    if (!(scroller instanceof Element) || !scroller.closest(".pn-frame--mac")) return;

    scroller.classList.add("is-scrolling");
    clearTimeout(scroller.scrollTimer);
    scroller.scrollTimer = setTimeout(() => scroller.classList.remove("is-scrolling"), 800);
  },
  true,
);
