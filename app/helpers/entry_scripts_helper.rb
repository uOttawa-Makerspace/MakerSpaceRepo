# frozen_string_literal: true

# The page scripts under app/javascript/entrypoints, each written in JavaScript
# or in TypeScript. Views and layouts name them without the ending.
module EntryScriptsHelper
  ENTRYPOINTS = Rails.root.join("app/javascript/entrypoints")

  # The file of the entrypoint called name, "keys.ts" or "keys.js"; nil when
  # there is none.
  def entry_script(name)
    ["#{name}.ts", "#{name}.js"].find { |file| ENTRYPOINTS.join(file).exist? }
  end

  # vite_javascript_tag for the entrypoint called name. Vite itself looks for
  # name.js, so the file is named here; a name with no file raises as before.
  def entry_script_tag(name, **options)
    vite_javascript_tag(entry_script(name) || name, **options)
  end
end
