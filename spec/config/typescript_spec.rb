# frozen_string_literal: true

require "spec_helper"

# Rules for the app's TypeScript that neither tsc nor ESLint checks
# ("TypeScript" in doc/maintenance.md).
RSpec.describe "TypeScript files" do
  root = File.expand_path("../..", __dir__)
  scripts = Dir[File.join(root, "app/javascript/**/*.{js,ts}")]
  typescript = scripts.grep(/\.ts\z/)

  # [file, line number, line] of every line of the TypeScript files that matches
  matching = lambda do |pattern|
    typescript.flat_map do |file|
      File.readlines(file, encoding: "UTF-8").filter_map.with_index(1) do |line, number|
        "#{file.delete_prefix("#{root}/")}:#{number}: #{line.strip}" if line.match?(pattern)
      end
    end
  end

  it "are there to be checked" do
    expect(typescript).not_to be_empty
  end

  it "never stand beside a JavaScript file of the same name" do
    twice = scripts.map { |file| file.sub(/(\.d)?\.(js|ts)\z/, "") }.tally.select { |_name, count| count > 1 }

    expect(twice.keys).to be_empty
  end

  # a type position; comment lines are prose
  any_type = %r{\A(?!\s*(//|/?\*)).*([:<|&,(=\[>]|\bas\b)\s*any\b}

  it "use no any type" do
    expect(matching.call(any_type)).to be_empty
  end

  it "would be caught using any in each of its usual places" do
    uses = ["let a: any;", "b as any", "Array<any>", "Record<string, any>", "() => any", "type C = any;",
            "string | any"]

    expect(uses).to all(match(any_type))
    expect("// for any item").not_to match(any_type)
  end

  # its targets and values are any, which the example above cannot see from a .ts file
  it "do not import the untyped controller helper" do
    expect(matching.call(/["'][^"']*accessor_controller(\.js)?["']/)).to be_empty
  end

  it "give a reason with every suppressed type error" do
    expect(matching.call(/@ts-(ignore|nocheck)|@ts-expect-error(?!:? +\w+)/)).to be_empty
  end

  it "are loaded by views through entry_script_tag, which finds either ending" do
    by_ending = %r{vite_(javascript|typescript)_tag[\s(]*['"]|entrypoints/[^'"]*\.(js|ts)\b}
    direct = Dir[File.join(root, "app/{views,components}/**/*.erb")].select do |file|
      File.read(file, encoding: "UTF-8").match?(by_ending)
    end

    expect(direct).to be_empty
  end
end
