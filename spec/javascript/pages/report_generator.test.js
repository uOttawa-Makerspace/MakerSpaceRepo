// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";

// The Chart.js class Chartkick hands out: only the option trees the report
// page changes.
const library = vi.hoisted(() => ({
  overrides: { pie: { plugins: { legend: { labels: {} } } } },
  defaults: { plugins: { tooltip: { callbacks: {} } } },
}));
vi.mock("chartkick/chart.js", () => {
  globalThis.Chartkick = { adapters: [{ library }] };
  return {};
});

await import("../../../app/javascript/entrypoints/report_generator.js");

const generateLabels =
  library.overrides.pie.plugins.legend.labels.generateLabels;
const afterTitle = library.defaults.plugins.tooltip.callbacks.afterTitle;

describe("report generator charts", () => {
  it("exposes the Chart.js class as window.AChart", () => {
    expect(window.AChart).toBe(library);
  });

  it("labels each pie slice with its share of the total, to two decimals", () => {
    const chart = {
      data: {
        labels: ["Engineering", "Science", "Arts"],
        datasets: [
          { data: [1, 1, 1], backgroundColor: ["#a00", "#0a0", "#00a"] },
        ],
      },
    };

    expect(generateLabels(chart)).toEqual([
      { text: "Engineering 33.33%", fillStyle: "#a00", index: 0 },
      { text: "Science 33.33%", fillStyle: "#0a0", index: 1 },
      { text: "Arts 33.33%", fillStyle: "#00a", index: 2 },
    ]);
  });

  it("reads only the first dataset of a pie chart", () => {
    const chart = {
      data: {
        labels: ["Yes", "No"],
        datasets: [
          { data: [3, 1], backgroundColor: ["red", "blue"] },
          { data: [100, 100], backgroundColor: ["green", "black"] },
        ],
      },
    };

    expect(generateLabels(chart).map((label) => label.text)).toEqual([
      "Yes 75.00%",
      "No 25.00%",
    ]);
  });

  it("labels slices NaN% when every value is zero", () => {
    const chart = {
      data: {
        labels: ["None"],
        datasets: [{ data: [0], backgroundColor: ["grey"] }],
      },
    };

    expect(generateLabels(chart)[0].text).toBe("None NaN%");
  });

  it("adds the hovered point's share of its dataset under the tooltip title", () => {
    const items = [{ dataset: { data: [2, 6, 0] }, dataIndex: 1 }];

    expect(afterTitle(items)).toBe("75.00%");
  });

  it("reads only the first hovered item", () => {
    const items = [
      { dataset: { data: [1, 3] }, dataIndex: 0 },
      { dataset: { data: [5, 5] }, dataIndex: 1 },
    ];

    expect(afterTitle(items)).toBe("25.00%");
  });
});
