import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8');
const source = read('ets/pages/MountainScene.ets');
const rangeWidth = Function(stripTypeScriptTypes(source.split('@Component')[0]) + '\nreturn rangeWidth;')();
const sizes = [[338, 218], [280, 276], [400, 340], [559, 276], [560, 310], [760, 350], [960, 310], [960, 480]];

for (const mode of ['base', 'dark']) {
  const sky = read(`resources/${mode}/media/mountain_sky.svg`);
  const range = read(`resources/${mode}/media/mountain_range.svg`);
  test(`${mode}: no partial sky rectangles or opaque range backdrop`, () => {
    assert.equal(sky.match(/<rect /g).length, 3);
    assert.equal(sky.match(/<rect width="1000" height="400" fill="url\(#\w+\)"\/>/g).length, 3);
    assert.doesNotMatch(range, /<rect/);
    for (const svg of [sky, range]) {
      for (const [, id] of svg.matchAll(/url\(#(\w+)\)/g)) assert.ok(svg.includes(`id="${id}"`));
    }
  });

  test(`${mode}: fit the disc, summit and left foothills around the text`, () => {
    assert.match(source, /Alignment.BottomEnd/);
    assert.match(source, /\.aspectRatio\(500 \/ 400\)\s*\.objectFit\(ImageFit.Contain\)/);
    assert.match(range, /viewBox="0 0 500 400"/);
    assert.match(range, /transform="translate\(-500 0\)"/);
    const [, cx, cy, radius] = range.match(/<circle cx="(\d+)" cy="(\d+)" r="(\d+)" [^>]*fill-opacity="1"/).map(Number);
    const ridge = range.match(/fill="url\(#rock\)" d="([^V]+)/)[1];
    const summit = points(ridge).reduce((a, b) => a[1] < b[1] ? a : b);
    assert.deepEqual(summit, [858, 157]);
    const foothills = points(range.match(/fill="url\(#far\)" d="([^V]+)/)[1]);
    assert.deepEqual(foothills[0], [500, 400]);
    for (const [w, h] of sizes) {
      const wide = w >= 560, floating = h === 218;
      const width = rangeWidth(w, h, wide), scale = width / 500;
      assert.ok(width <= w && scale * 400 <= h);
      const x = u => w - (1000 - u) * scale;
      const y = v => h - (400 - v) * scale;
      const right = floating ? 18 + 0.58 * w : w * (wide ? 0.5 : 0.62);
      const bottom = h - (floating ? 50 : wide ? 60 : 76);
      assert.ok(x(cx - radius) > right && x(cx + radius) < w);
      assert.ok(y(cy - radius) > (floating ? 48 : 0) && y(cy + radius) < (floating ? bottom : h));
      assert.ok(x(summit[0]) > right && x(summit[0]) < w && y(summit[1]) > 0 && y(summit[1]) < (floating ? bottom : h));
      // The far ridge is a polyline; intersect it with the text's right edge.
      for (let i = 1; i < foothills.length; i++) {
        const [a, b] = foothills[i - 1], [c, d] = foothills[i];
        if (x(a) > right) break;
        const t = Math.min(1, (right - x(a)) / (x(c) - x(a)));
        assert.ok(Math.min(y(b), y(b + (d - b) * t)) > bottom, `${w}x${h}`);
      }
    }
  });
}

function points(path) {
  return [...path.matchAll(/[ML](\d+) (\d+)/g)].map(([, x, y]) => [Number(x), Number(y)]);
}
