# frozen_string_literal: true

require_relative 'support/layout_checks'

# Data that stretches the layout, drawn in every view on TRMNL OG and TRMNL X, landscape and portrait.
# The checks are in tests/support/layout_checks.rb; the forecasts are the fixtures plugin_spec.rb uses.
RSpec.describe 'Weather Curve layout' do
  def fixture(name) = JSON.parse(File.read(File.join(__dir__, 'fixtures', name)))

  # Open-Meteo answers by what is asked: the forecast with the UV index, or the UV index alone after the DWD.
  let(:mocks) do
    forecast = ->(request) { { json: fixture(request[:url].include?('hourly=') ? 'open-meteo-with-uv.json' : 'open-meteo-uv.json') } }
    { 'https://api.brightsky.dev/*' => { json: fixture('brightsky.json') }, 'https://api.open-meteo.com/*' => forecast }
  end

  # French, the longest labels ("100 % de risque de précip."), with the UV index and a long place name.
  def long_french = { mocks:, custom_fields: { 'lat_lon' => '52.5200,13.4050', 'language' => 'fr', 'show_uv' => 'true',
                                               'location_name' => 'Saint-Rémy-de-Provence, Bouches-du-Rhône' } }
  # Danish with the UV index: the widest stat labels (HØJEST, LAVEST, NEDBØR) and the longest condition ("Delvist skyet").
  def danish
    cloudy = fixture('brightsky.json').tap { |data| data['weather'].each { it['icon'] = 'partly-cloudy-night' } }
    { mocks: mocks.merge('https://api.brightsky.dev/*' => { json: cloudy }),
      custom_fields: { 'lat_lon' => '55.6761,12.5683', 'language' => 'da', 'show_uv' => 'true',
                       'location_name' => 'Nørre Alslev, Guldborgsund Kommune' } }
  end
  # Fahrenheit and 12-hour times from Open-Meteo, with the UV index and a long place name.
  def fahrenheit = { mocks:, custom_fields: { 'lat_lon' => '40.7128,-74.0060', 'language' => 'en', 'units' => 'fahrenheit',
                                              'show_uv' => 'true', 'location_name' => 'Lake Havasu City, Arizona' } }
  # Dates under the weekdays: month first (Fahrenheit, US) and the German day-first dots.
  def dates_us = fahrenheit.tap { it[:custom_fields]['show_dates'] = 'true' }
  def dates_german = { mocks:, custom_fields: { 'lat_lon' => '52.5200,13.4050', 'language' => 'de', 'show_uv' => 'true',
                                                'show_dates' => 'true' } }

  # The weather service down: the empty state, in German.
  def no_forecast = { mocks: { '*' => { status: 500, body: '' } },
                      custom_fields: { 'lat_lon' => '52.5200,13.4050', 'language' => 'de' } }

  # Open-Meteo rate-limited (429): its longest text, in French.
  def open_meteo_busy = { mocks: { '*' => { status: 429, body: '{"error":true,"reason":"Daily API request limit exceeded"}' } },
                          custom_fields: { 'lat_lon' => '40.7128,-74.0060', 'language' => 'fr' } }

  # The same in Danish.
  def open_meteo_busy_danish = { mocks: { '*' => { status: 429, body: '' } },
                                 custom_fields: { 'lat_lon' => '40.7128,-74.0060', 'language' => 'da' } }

  # Open-Meteo busy, MET Norway's backup instead: no rain, its credit beside a long place name, in French.
  def met_norway = { mocks: { 'https://api.open-meteo.com/*' => { status: 429, body: '' },
                              'https://api.met.no/*' => { json: fixture('met-norway.json') } },
                     custom_fields: { 'lat_lon' => '40.7128,-74.0060', 'language' => 'fr',
                                      'location_name' => 'Saint-Rémy-de-Provence, Bouches-du-Rhône' } }

  # Both down after midnight: the last forecast kept, its first day dropped, 6 days left.
  def kept_six_days
    last = trmnl.transform(mocks: { '*' => { json: fixture('open-meteo.json') } },
                           custom_fields: { 'lat_lon' => '40.7128,-74.0060' }).data
    last['updated'] = "#{last['days'][0]['date']}T22:00:00+02:00"
    { mocks: { '*' => { status: 429, body: '' } }, custom_fields: { 'lat_lon' => '40.7128,-74.0060', 'language' => 'fr' },
      previous_merge_variables: last, now: Time.parse(last['updated']) + 11 * 3600 }
  end

  # No DWD station near and MET Norway down: the longest empty text, in French.
  def no_station = { mocks: { 'https://api.brightsky.dev/*' => { status: 404, json: { 'detail' => 'No sources match your criteria' } },
                              '*' => { status: 503, body: '' } },
                     custom_fields: { 'lat_lon' => '40.7128,-74.0060', 'data_source' => 'dwd', 'language' => 'fr' } }

  it_behaves_like 'a layout that holds up',
                  'long French labels' => :long_french, 'Fahrenheit and 12-hour times' => :fahrenheit,
                  'no forecast' => :no_forecast, 'Open-Meteo busy' => :open_meteo_busy,
                  'MET Norway backup' => :met_norway, 'last forecast, 6 days' => :kept_six_days,
                  'no DWD station near' => :no_station, 'Danish' => :danish,
                  'Open-Meteo busy, Danish' => :open_meteo_busy_danish,
                  'dates, Fahrenheit' => :dates_us, 'dates, German' => :dates_german
end
