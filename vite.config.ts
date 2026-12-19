import { defineConfig } from "vite";
import RubyPlugin from "vite-plugin-ruby";
import { iconFontDisplay } from "./config/vite/icon_font_display.mjs";

export default defineConfig({
  build: {
    sourcemap: false,
  },
  plugins: [RubyPlugin()],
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
    cors: true,
    allowedHosts: true,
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
