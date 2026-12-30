// Types for the packages that ship none, limited to what this app calls. Add a
// member here when a script first uses it. Declarations only, nothing here is
// built.

declare module "bootstrap" {
  export class Component {
    static EVENT_KEY: string;
    constructor(element: string | Element, options?: Record<string, unknown>);
    static getInstance<T extends Component>(
      this: new (element: Element) => T,
      element: string | Element,
    ): T | null;
    static getOrCreateInstance<T extends Component>(
      this: new (element: Element) => T,
      element: string | Element,
      options?: Record<string, unknown>,
    ): T;
    dispose(): void;
  }
  class Toggled extends Component {
    show(): void;
    hide(): void;
  }
  export class Modal extends Toggled {}
  export class Tab extends Component {
    show(): void;
  }
  export class Toast extends Toggled {
    isShown(): boolean;
  }
  export class Collapse extends Toggled {}
  export class Tooltip extends Toggled {}
  export class Popover extends Toggled {}
  export class Dropdown extends Toggled {}
  export class Offcanvas extends Toggled {}
  export class Carousel extends Component {
    pause(): void;
  }
}

declare module "bootstrap/js/src/util/scrollbar.js" {
  export default class ScrollBarHelper {
    reset(): void;
  }
}

declare module "@hotwired/turbo-rails" {
  export const Turbo: {
    visit(
      location: string | URL | Location,
      options?: { action?: "advance" | "replace" | "restore" },
    ): void;
    renderStreamMessage(message: string): void;
    cache: { exemptPageFromCache(): void };
    navigator: {
      restorationIdentifier: string;
      history: { replace(location: URL, restorationIdentifier: string): void };
    };
  };
}

declare module "@rails/actioncable" {
  export interface Subscription {
    perform(action: string, data?: object): void;
    send(data: object): void;
    unsubscribe(): void;
  }
  export interface Consumer {
    subscriptions: {
      create<Callbacks extends object>(
        channel: string | ({ channel: string } & Record<string, unknown>),
        callbacks?: Callbacks & ThisType<Subscription & Callbacks>,
      ): Subscription & Callbacks;
    };
  }
  export function createConsumer(url?: string): Consumer;
}

declare module "@rails/activestorage" {
  export function start(): void;
}

declare module "sortablejs" {
  export interface SortableEvent {
    from: HTMLElement;
    to: HTMLElement;
    item: HTMLElement;
    oldIndex?: number;
    newIndex?: number;
  }
  export default class Sortable {
    constructor(element: Element, options?: Record<string, unknown>);
    static create(
      element: Element,
      options?: Record<string, unknown>,
    ): Sortable;
    option(name: string, value: unknown): void;
    destroy(): void;
  }
}

declare module "js-cookie" {
  const Cookies: {
    get(name: string): string | undefined;
    set(
      name: string,
      value: string,
      options?: {
        expires?: number;
        sameSite?: "lax" | "strict" | "none";
        path?: string;
      },
    ): void;
  };
  export default Cookies;
}

declare module "flatpickr/dist/esm/l10n/fr.js" {
  export const French: import("flatpickr/dist/types/locale").CustomLocale;
}
