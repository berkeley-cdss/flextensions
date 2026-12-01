# frozen_string_literal: true

# Chrome 158 rejects the "*" origin that Capybara 3.40.0 passes to the CDP
# Storage.clearDataForOrigin command at the end of ChromeDriver#reset!, so every
# browser test fails in teardown with "invalid argument: * is not a valid URL".
#
# When Chrome rejects "*", clear all cookies and the local storage of the page
# that was open instead. Older Chrome versions keep the original behavior.
#
# Remove this once a Capybara release includes a fix:
# https://github.com/teamcapybara/capybara/issues/2865
require 'capybara/selenium/driver'

module CapybaraChromeResetFix
  def reset!
    origin = reset_origin
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError => e
    raise unless e.message.include?('is not a valid URL')

    execute_cdp('Network.clearBrowserCookies')
    execute_cdp('Storage.clearDataForOrigin', origin: origin, storageTypes: 'local_storage') if origin && clear_all_storage?
  end

  private

  # The origin of the page open before the reset navigates to about:blank.
  def reset_origin
    return unless @browser

    uri = URI.parse(current_url.to_s)
    return unless %w[http https].include?(uri.scheme) && uri.host

    "#{uri.scheme}://#{uri.host}#{":#{uri.port}" unless uri.port == uri.default_port}"
  rescue URI::InvalidURIError, Selenium::WebDriver::Error::WebDriverError
    nil
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(CapybaraChromeResetFix)
