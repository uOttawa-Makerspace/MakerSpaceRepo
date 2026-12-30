import "chartkick/chart.js";

let Chart = Chartkick.adapters[0].library;
window.AChart = Chart;
// Add percentages to legend
Chart.overrides["pie"].plugins.legend.labels.generateLabels = (
  chart: import("chart.js").Chart,
) => {
  const datasets = chart.data.datasets;
  let sum = 0;
  // Chartkick's data are numbers, with a colour for each slice of a pie
  for (let data of datasets[0].data as number[]) {
    sum += data;
  }
  return (datasets[0].data as number[]).map((data, i) => ({
    text: `${chart.data.labels![i]} ${((data * 100) / sum).toFixed(2)}%`,
    fillStyle: (datasets[0].backgroundColor as string[])[i],
    index: i,
  }));
};

// Add percentages to everything else
// Since above doesn't apply to bar charts
Chart.defaults.plugins.tooltip.callbacks.afterTitle = (item) => {
  let chart = item[0];
  let sum = 0;
  for (let data of chart.dataset.data as number[]) {
    sum += data;
  }
  let thisPoint = (chart.dataset.data as number[])[chart.dataIndex];
  return ((thisPoint * 100) / sum).toFixed(2) + "%";
};
