# Chrome 158 rejects the wildcard origin Capybara 3.40 uses after navigating
# to about:blank. Remove this fallback when upgrading to a fixed release.
# https://github.com/teamcapybara/capybara/issues/2865
module ChromeSessionReset
  def reset!
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError => e
    raise unless e.message.include?('* is not a valid URL')

    execute_cdp('Network.clearBrowserCookies')
    execute_cdp('Storage.clearDataForOrigin', origin: session.server.base_url, storageTypes: storage_types_to_clear)
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeSessionReset)
