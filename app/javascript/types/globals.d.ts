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
  // set by an inline script on the new printer issue page
  const issueSummary: Record<string, Record<string, unknown>>;

  function debounce<Args extends unknown[]>(
    func: (...args: Args) => void,
    wait: number,
    immediate?: boolean,
  ): (...args: Args) => void;
  function check_proficient_project(id: string): void;
  function check_learning_module(id: string): void;

  interface Window {
    YT?: { Player?: typeof YT.Player };
    onYouTubeIframeAPIReady?: () => void;
    API?: unknown;
    API_1484_11?: unknown;
    AChart?: unknown;
    debounce: typeof debounce;
    examResponse(examId: number, answerId: number): Promise<void>;
    dragndrop(event: DragEvent): void;
    dragover(event: Event): void;
    findSession(tableClass: string, id?: string): void;
    selectAll(tableId: string): boolean;
    copyField(id: string, button: HTMLElement): void;
    toggleTheme(): void;
    showPass(): void;
    hidePass(): void;
    togglePass(): void;
    setProficientProject(): void;
    check_proficient_project: typeof check_proficient_project;
    setLearningModule(): void;
    check_learning_module: typeof check_learning_module;
    fetch_attachment_name(): void;
    fetch_attachment_name_2(): void;
  }
}
