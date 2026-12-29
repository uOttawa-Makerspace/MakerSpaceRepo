# frozen_string_literal: true

module FormCrawl
  # Counts the <form> tags a page writes. The HTML5 parser drops a form written inside another one, so a page
  # that writes more forms than it has holds a nested one. Text in scripts and comments is not a tag.
  class WrittenForms < Nokogiri::XML::SAX::Document
    attr_reader :count

    def self.count(html)
      return 0 if html.empty? # a redirect; the parser refuses it

      new.tap { |forms| Nokogiri::HTML4::SAX::Parser.new(forms, "UTF-8").parse(html) }.count
    end

    def initialize
      super
      @count = 0
    end

    def start_element(name, _attributes = [])
      @count += 1 if name == "form"
    end
  end
end
