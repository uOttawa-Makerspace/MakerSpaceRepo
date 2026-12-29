# frozen_string_literal: true

# Runs a block in a browser that runs none of the page's scripts, and turns them on again however it ends: the
# browser is reused by the next example.
module WithoutScripts
  def without_scripts
    page.driver.browser.execute_cdp("Emulation.setScriptExecutionDisabled", value: true)
    yield
  ensure
    page.driver.browser.execute_cdp("Emulation.setScriptExecutionDisabled", value: false)
  end
end

RSpec.configure { |config| config.include WithoutScripts, type: :system }
