# frozen_string_literal: true

require "rails_helper"

RSpec.describe EntryScriptsHelper do
  describe "#entry_script" do
    around do |example|
      Dir.mktmpdir do |folder|
        @folder = Pathname(folder)
        example.run
      end
    end

    before { stub_const("EntryScriptsHelper::ENTRYPOINTS", @folder) }

    it "names the TypeScript file" do
      FileUtils.touch(@folder.join("keys.ts"))

      expect(helper.entry_script("keys")).to eq("keys.ts")
    end

    it "names the JavaScript file" do
      FileUtils.touch(@folder.join("keys.js"))

      expect(helper.entry_script("keys")).to eq("keys.js")
    end

    it "is nil when the entrypoint has neither" do
      FileUtils.touch(@folder.join("keys.scss"))

      expect(helper.entry_script("keys")).to be_nil
    end
  end

  describe "#entry_script_tag" do
    # one of each kind, whichever way each is written today
    %w[application keys sub_space_booking].each do |name|
      it "loads the built #{name} script and passes the options on" do
        tag = helper.entry_script_tag(name, "data-turbo-track": "reload")

        expect(tag).to match(%r{<script[^>]*src="/vite-test/assets/#{name}-[\w-]+\.js"[^>]*>})
        expect(tag).to include('data-turbo-track="reload"')
      end
    end

    it "asks Vite for the file that is there, with its ending" do
      Dir.mktmpdir do |folder|
        FileUtils.touch(File.join(folder, "not_built.ts"))
        stub_const("EntryScriptsHelper::ENTRYPOINTS", Pathname(folder))

        expect { helper.entry_script_tag("not_built") }
          .to raise_error(ViteRuby::MissingEntrypointError, %r{entrypoints/not_built\.ts})
      end
    end

    it "raises for a name with no script, like vite_javascript_tag" do
      expect { helper.entry_script_tag("no_such_entry") }.to raise_error(ViteRuby::MissingEntrypointError)
    end
  end
end
