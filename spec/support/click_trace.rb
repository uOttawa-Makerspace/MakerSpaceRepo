# frozen_string_literal: true

# A record of what the browser did with each press, kept for failure diagnostics
# (spec/support/system_diagnostics.rb). A click that chromedriver reports as done
# but that changed nothing on the page cannot be explained from a screenshot:
# this shows which element was under the pointer, whether a script cancelled the
# event, the radio or checkbox state after it, the scroll position, and the
# forms the browser refused (`invalid`) or sent (`submit`).
#
# The script runs in every document the test browser opens (Chrome's
# Page.addScriptToEvaluateOnNewDocument, added when the browser starts) and keeps
# the last LIMIT events in the tab's sessionStorage, so they survive page loads.
# It records element names (tag, id, name, type), never what was typed.
module ClickTrace
  KEY = "mr-click-trace"
  LIMIT = 80

  SCRIPT = <<~JS.freeze
    (function () {
      var KEY = #{KEY.to_json}, LIMIT = #{LIMIT};
      function now() { return Math.round(performance.timeOrigin + performance.now()); }
      function name(el) {
        if (!el || !el.tagName) return el === document ? "document" : String(el);
        var s = el.tagName.toLowerCase();
        if (el.id) s += "#" + el.id;
        if (el.name) s += "[name=" + el.name + "]";
        if (el.type && el.tagName !== "BUTTON") s += "[type=" + el.type + "]";
        return s.slice(0, 120);
      }
      var seq = 0;
      function update(change) {
        try {
          var list = change(JSON.parse(sessionStorage.getItem(KEY) || "[]"));
          sessionStorage.setItem(KEY, JSON.stringify(list.slice(-LIMIT)));
        } catch (e) { /* storage full or unavailable: the trace is best effort */ }
      }
      function record(event) {
        var target = event.target;
        var entry = { id: now() + "-" + (seq += 1), at: now(), path: location.pathname, type: event.type,
                      target: name(target), scrollY: Math.round(window.scrollY) };
        if (typeof event.clientX === "number") {
          entry.x = Math.round(event.clientX);
          entry.y = Math.round(event.clientY);
          entry.hit = name(document.elementFromPoint(event.clientX, event.clientY));
        }
        update(function (list) { return list.concat([entry]); });
        // Once the event has reached every listener: was it cancelled, and the box's state after it.
        setTimeout(function () {
          update(function (list) {
            list.forEach(function (saved) {
              if (saved.id !== entry.id) return;
              saved.prevented = event.defaultPrevented;
              if (target && (target.type === "radio" || target.type === "checkbox")) saved.checked = target.checked;
            });
            return list;
          });
        }, 0);
      }
      ["pointerdown", "mousedown", "mouseup", "click", "invalid", "submit"].forEach(function (type) {
        window.addEventListener(type, record, true);
      });
    })();
  JS

  module_function

  # Chrome adds the script to the tab that is current when the browser starts;
  # a window a spec opens later is not traced.
  def install(browser)
    browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: SCRIPT)
  end

  # The recorded events at or after `since` (epoch milliseconds), oldest first.
  def entries(page, since: 0)
    raw = page.evaluate_script("sessionStorage.getItem(#{KEY.to_json})")
    JSON.parse(raw || "[]").select { |entry| entry["at"] >= since }
  end

  def format(entry, origin_ms)
    pointer = entry.key?("x") ? " at (#{entry['x']},#{entry['y']}) hit #{entry['hit']}" : ""
    state = entry.key?("checked") ? " checked=#{entry['checked']}" : ""
    Kernel.format("t=%<t>7d  %<type>-11s %<target>-50s%<pointer>s prevented=%<prevented>s%<state>s " \
                  "scrollY=%<scroll>s  %<path>s",
                  t: entry["at"] - origin_ms, type: entry["type"], target: entry["target"], pointer:,
                  prevented: entry["prevented"], state:, scroll: entry["scrollY"], path: entry["path"])
  end
end
