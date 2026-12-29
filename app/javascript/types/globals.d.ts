// HTMLElement.flatpickr(), which importing flatpickr adds to every element
/// <reference types="flatpickr/dist/types/globals" />

// Names that exist on the page without being imported: set on window by a
// script of the app, by a library's own script tag or by an inline script in a
// view. Declarations only, nothing here is built.
export {};

declare global {
  // the Turbo that importing @hotwired/turbo-rails puts on the page
  const Turbo: typeof import("@hotwired/turbo-rails").Turbo;
  // the flatpickr module sets window.flatpickr when it is imported
  const flatpickr: typeof import("flatpickr").default;
  // set by the YouTube iframe API script
  namespace YT {
    class Player {
      constructor(id: string);
      pauseVideo(): void;
    }
  }
  // chartkick/chart.js sets window.Chartkick, with Chart.js as its adapter
  const Chartkick: {
    adapters: { library: typeof import("chart.js").Chart }[];
  };
  // set by an inline script on the new printer issue page
  const issueSummary: Record<string, Record<string, unknown>>;

  function check_proficient_project(id: string): void;
  function check_learning_module(id: string): void;

  // events of Turbo and of this app, listened to on the document
  interface DocumentEventMap {
    "turbo:before-render": CustomEvent<{ newBody: HTMLElement }>;
    "toast:show": CustomEvent<{
      message: string;
      type?: string;
      link?: { text: string; href: string } | null;
    }>;
  }

  interface Window {
    YT?: { Player?: typeof YT.Player };
    onYouTubeIframeAPIReady?: () => void;
    API?: unknown;
    API_1484_11?: unknown;
    AChart?: unknown;
    // set by Cloudflare Turnstile's script tag
    turnstile?: {
      render(element: Element, options: { sitekey?: string }): string;
      remove(widgetId: string): void;
    };
    examResponse(examId: number, answerId: number): Promise<void>;
    dragndrop(event: DragEvent): void;
    dragover(event: Event): void;
    findSession(tableClass: string, id?: string): void;
    selectAll(tableId: string): boolean;
    copyField(id: string, button: HTMLElement): void;
    toggleTheme(): void;
    showPass(): void;
    hidePass(): void;
    setProficientProject(): void;
    check_proficient_project: typeof check_proficient_project;
    setLearningModule(): void;
    check_learning_module: typeof check_learning_module;
    fetch_attachment_name(): void;
    fetch_attachment_name_2(): void;
  }
}
