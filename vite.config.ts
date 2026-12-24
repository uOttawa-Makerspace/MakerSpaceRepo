import { join } from "node:path";
import { defineConfig } from "vite";
import RubyPlugin from "vite-plugin-ruby";
import { iconFontDisplay } from "./config/vite/icon_font_display.mjs";

// The dev server gives pages the app's own files and the packages. RubyPlugin allows the whole project and server.fs.allow
// can only add to that, so the list is set once the configuration is complete.
const pageFilesOnly = {
  name: "page-files-only",
  configResolved({ server }) {
    server.fs.allow = ["app", "node_modules"].map((folder) =>
      join(import.meta.dirname, folder),
    );
  },
};

export default defineConfig({
  build: {
    sourcemap: false,
  },
  plugins: [RubyPlugin(), pageFilesOnly],
  css: {
    postcss: { plugins: [iconFontDisplay] },
    preprocessorOptions: {
      scss: {
        quietDeps: true,
        silenceDeprecations: ["import", "global-builtin", "color-functions"],
      },
    },
  },
  server: {
    host: "0.0.0.0",
    port: 3036,
    strictPort: true,
    hmr: {
      host: "localhost",
      clientPort: 3036,
    },
    watch: {
      usePolling: true,
      interval: 100,
    },
  },
  optimizeDeps: {
    include: [
      "bootstrap",
      "@popperjs/core",
      "@fullcalendar/core",
      "@fullcalendar/daygrid",
      "@fullcalendar/timegrid",
      "@fullcalendar/interaction",
      "@fullcalendar/rrule",
    ],
  },
});
