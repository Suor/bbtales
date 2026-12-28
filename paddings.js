// Paddings of windows as seen, in whole pixels: from the visible edge of a window to the nearest
// visible pixel in it, a letter's or a picture's one, not to the edge of their boxes. The metal at
// the top and the bottom of the game's frames is a border, an eye counts from it.
// paddings('.popup') -> [{Window, Top, Right, Bottom, Left, Uneven}] of those shown,
// null for a side nothing stands at.
var paddings = (function () {
    // A shadow or a soft edge is not what an eye takes for a border
    var OPAQUE = 200;
    // Where the metal ends, in parts of the height
    var METAL = {'popup_background_600x300.png': [8 / 300, 7 / 300],
                 'popup_background_449x250.png': [7 / 250, 6 / 250]};
    var inks = {}, ascents = {};
    var canvas = document.createElement('canvas'), ctx = canvas.getContext('2d');

    // [left, top, right, bottom] of the opaque part of what's drawn, null when all is clear
    function inkOf(_w, _h) {
        var data = ctx.getImageData(0, 0, _w, _h).data, l = _w, t = _h, r = 0, b = 0;
        for (var y = 0, i = 3; y < _h; y++) for (var x = 0; x < _w; x++, i += 4) {
            if (data[i] < OPAQUE) continue;
            if (x < l) l = x;
            if (x >= r) r = x + 1;
            if (y < t) t = y;
            b = y + 1;
        }
        return r ? [l, t, r, b] : null;
    }

    // In parts of the picture's size: {Ink, Width, Height}, undefined while it loads
    function pictureOf(_url) {
        if (_url in inks) return inks[_url];
        var img = new Image();
        inks[_url] = undefined;
        img.onload = function () {
            var w = canvas.width = img.naturalWidth, h = canvas.height = img.naturalHeight;
            var ink = [0, 0, w, h];
            // A picture of another site can't be read
            try { ctx.drawImage(img, 0, 0); ink = inkOf(w, h); } catch (e) {}
            inks[_url] = {Width: w, Height: h,
                Ink: ink && [ink[0] / w, ink[1] / h, ink[2] / w, ink[3] / h]};
        };
        img.onerror = function () { inks[_url] = {Width: 0, Height: 0, Ink: null}; };
        img.src = _url;
        // The page has it already
        if (img.complete && img.naturalWidth) img.onload();
        return inks[_url];
    }

    function within(_rect, _part) {
        var w = _rect.right - _rect.left, h = _rect.bottom - _rect.top;
        return {left: _rect.left + w * _part[0], top: _rect.top + h * _part[1],
                right: _rect.left + w * _part[2], bottom: _rect.top + h * _part[3]};
    }

    function crop(_a, _b) {
        var r = {left: Math.max(_a.left, _b.left), top: Math.max(_a.top, _b.top),
                 right: Math.min(_a.right, _b.right), bottom: Math.min(_a.bottom, _b.bottom)};
        return r.right > r.left && r.bottom > r.top ? r : null;
    }

    function isClear(_color) { return _color == 'transparent' || /^rgba.*, 0\)$/.test(_color); }

    // What an element itself paints: its picture, background or border; undefined while loading
    function paintOf(_el, _style) {
        var rect = _el.getBoundingClientRect(), tag = _el.tagName.toLowerCase();
        if (!isClear(_style.backgroundColor)) return rect;
        if (parseFloat(_style.borderTopWidth) && !isClear(_style.borderTopColor)) return rect;
        if (tag == 'canvas' || tag == 'video' || tag == 'svg') return rect;
        var url = tag == 'img' ? _el.src
            : (/url\(["']?(.*?)["']?\)/.exec(_style.backgroundImage) || [])[1];
        if (!url) return /gradient/.test(_style.backgroundImage) ? rect : null;
        var picture = pictureOf(url);
        if (!picture || !picture.Ink) return picture && null;
        if (tag == 'img') return within(rect, picture.Ink);
        var size = _style.backgroundSize.split(' '), pos = _style.backgroundPosition.split(' ');
        var full = [rect.right - rect.left, rect.bottom - rect.top];
        if (size[0] == 'cover') return rect;
        var px = [size[0], size[1] || 'auto'].map(function (s, i) {
            return /%$/.test(s) ? full[i] * parseFloat(s) / 100 : parseFloat(s);
        });
        if (isNaN(px[0]) && isNaN(px[1])) px = [picture.Width, picture.Height];
        if (isNaN(px[0])) px[0] = px[1] * picture.Width / picture.Height;
        if (isNaN(px[1])) px[1] = px[0] * picture.Height / picture.Width;
        // Tiled, not just declared so
        if (!/no-repeat/.test(_style.backgroundRepeat)
            && (px[0] < full[0] - 1 || px[1] < full[1] - 1)) return rect;
        var at = px.map(function (s, i) {
            var p = pos[i] || '50%';
            return /%$/.test(p) ? (full[i] - s) * parseFloat(p) / 100 : parseFloat(p);
        });
        var left = rect.left + at[0], top = rect.top + at[1];
        var ink = within({left: left, top: top, right: left + px[0], bottom: top + px[1]}, picture.Ink);
        return crop(ink, rect);
    }

    // From the top of a line's box to its baseline
    function ascentOf(_font) {
        if (_font in ascents) return ascents[_font];
        var div = document.createElement('div');
        div.innerHTML = '<span>x</span><i style="display:inline-block;width:0;height:0"></i>';
        div.style.cssText = 'position:absolute;visibility:hidden;white-space:nowrap';
        div.style.font = _font;
        div.style.lineHeight = 'normal';
        document.body.appendChild(div);
        ascents[_font] = div.lastChild.getBoundingClientRect().bottom
            - div.firstChild.getBoundingClientRect().top;
        document.body.removeChild(div);
        return ascents[_font];
    }

    function lineInk(_text, _rect, _font) {
        var pad = 8, w = canvas.width = Math.ceil(_rect.right - _rect.left) + 2 * pad;
        var h = canvas.height = Math.ceil(_rect.bottom - _rect.top) + 2 * pad;
        ctx.font = _font;
        ctx.fillStyle = '#000';
        ctx.fillText(_text, pad, pad + ascentOf(_font));
        var ink = inkOf(w, h), x = _rect.left - pad, y = _rect.top - pad;
        return ink && {left: x + ink[0], top: y + ink[1], right: x + ink[2], bottom: y + ink[3]};
    }

    // Rects of a text's lines; one aligned to a side says nothing of the other
    function linesOf(_node, _style) {
        var text = _node.nodeValue, lines = [], range = document.createRange();
        for (var i = 0; i < text.length; i++) {
            range.setStart(_node, i);
            range.setEnd(_node, i + 1);
            var r = range.getClientRects()[0], last = lines[lines.length - 1];
            if (!r || r.right <= r.left) continue;
            if (last && Math.abs(last.Rect.top - r.top) < 2) {
                last.Text += text[i];
                last.Rect.right = r.right;
            } else lines.push({Text: text[i],
                Rect: {left: r.left, top: r.top, right: r.right, bottom: r.bottom}});
        }
        var font = [_style.fontStyle, _style.fontWeight, _style.fontSize, _style.fontFamily].join(' ');
        var upper = _style.textTransform == 'uppercase', align = _style.textAlign;
        return lines.map(function (l) {
            var ink = lineInk(upper ? l.Text.toUpperCase() : l.Text, l.Rect, font);
            if (ink) ink.Only = /center/.test(align) ? null : /right|end/.test(align) ? 'right' : 'left';
            return ink;
        });
    }

    function contentOf(_window, _box) {
        var found = [], loading = false;
        (function walk(_el, _clip) {
            var style = getComputedStyle(_el);
            if (style.display == 'none' || +style.opacity < 0.1) return;
            var seen = style.visibility != 'hidden', add = function (_rect) {
                var r = _rect && crop(_rect, _clip);
                if (r) { r.Only = _rect.Only; found.push(r); }
            };
            if (_el != _window && seen) {
                var paint = paintOf(_el, style);
                if (paint === undefined) loading = true;
                // One as big as the window is its background
                else if (paint && (paint.right - paint.left < 0.97 * (_box.right - _box.left)
                    || paint.bottom - paint.top < 0.5 * (_box.bottom - _box.top))) add(paint);
            }
            if (style.overflow != 'visible') _clip = crop(_el.getBoundingClientRect(), _clip);
            if (!_clip) return;
            [].forEach.call(_el.childNodes, function (n) {
                if (n.nodeType == 1) walk(n, _clip);
                else if (n.nodeType == 3 && seen && /\S/.test(n.nodeValue)) linesOf(n, style).forEach(add);
            });
        })(_window, _box);
        return loading ? undefined : found;
    }

    function measure(_window) {
        var box = paintOf(_window, getComputedStyle(_window));
        if (box === null) box = _window.getBoundingClientRect();
        var all = box && contentOf(_window, box);
        if (!all || !all.length) return null;
        var rect = _window.getBoundingClientRect(), height = rect.bottom - rect.top;
        var metal = METAL[(/[^\/"')]+\.png/.exec(getComputedStyle(_window).backgroundImage) || [])[0]];
        if (metal) box = {left: box.left, right: box.right,
                          top: rect.top + height * metal[0], bottom: rect.bottom - height * metal[1]};
        var gaps = function (_side) {
            return function (r) { return Math.round(Math.abs(box[_side] - r[_side])); };
        };
        var least = function (_rects, _side) {
            return _rects.length ? Math.min.apply(null, _rects.map(gaps(_side))) : null;
        };
        var res = {Top: least(all, 'top'), Bottom: least(all, 'bottom')};
        // One in the middle stands at no side, however wide it is, unless it's too close to them
        var isMiddle = function (r) { return gaps('left')(r) == gaps('right')(r); };
        ['left', 'right'].forEach(function (side) {
            var its = all.filter(function (r) { return !r.Only || r.Only == side; });
            var asides = its.filter(function (r) { return !isMiddle(r); });
            var gap = least(asides, side), middle = least(its, side);
            if (gap === null && middle < Math.min(res.Top, res.Bottom)) gap = middle;
            // Far from a side is in the middle too, a row of several
            if (gap > (box.right - box.left) / 8) gap = null;
            res[side == 'left' ? 'Left' : 'Right'] = gap;
        });
        var known = [res.Top, res.Right, res.Bottom, res.Left].filter(function (g) { return g !== null; });
        res.Uneven = Math.max.apply(null, known) != Math.min.apply(null, known);
        res.Window = (_window.id ? '#' + _window.id : '')
            + (_window.className ? '.' + _window.className.trim().split(/\s+/).join('.') : '');
        return res;
    }

    // Measured once till it changes, not while it moves or fades in
    return function (_selector) {
        return [].filter.call(document.querySelectorAll(_selector), function (w) {
            return w.offsetWidth && +getComputedStyle(w).opacity == 1
                && !w.querySelector('.velocity-animating');
        }).map(function (w) {
            var key = [w.offsetWidth, w.offsetHeight, w.innerHTML.length].join();
            if (!w.__paddings || w.__paddings.Key != key) w.__paddings = {Key: key, Value: measure(w)};
            var res = w.__paddings.Value;
            if (!res) w.__paddings = null;
            return res;
        }).filter(function (r) { return r; });
    };
})();
