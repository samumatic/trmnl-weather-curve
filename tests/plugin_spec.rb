# frozen_string_literal: true

# This plugin's tests, run with `trmnlp test` (add `--report report` for a page of every screen it drew).
# Docs: https://github.com/usetrmnl/trmnlp#testing-plugins
RSpec.describe 'Weather Curve (DWD)' do
  def fixture(name) = JSON.parse(File.read(File.join(__dir__, 'fixtures', name)))

  # Real responses: Bright Sky for Berlin, 2026-10-09; Open-Meteo for New York, 2026-10-19.
  let(:brightsky) { fixture('brightsky.json') }
  let(:open_meteo) { fixture('open-meteo.json') }
  let(:mocks) do
    { 'https://api.brightsky.dev/*' => { json: brightsky }, 'https://api.open-meteo.com/*' => { json: open_meteo } }
  end

  let(:custom_fields) { { 'lat_lon' => '52.5200,13.4050' } }

  # Every view on TRMNL's devices, a failing API and every select option, checked for page errors and leaked values.
  it_behaves_like 'a publishable recipe'

  def requested_hosts(fields)
    trmnl.transform(mocks:, custom_fields: fields).requests.map { URI(it[:url]).host }.uniq
  end

  describe 'data source' do
    it 'asks the DWD in Europe when Auto (and when never set)' do
      expect(requested_hosts('lat_lon' => '48.1351,11.5820')).to eq(['api.brightsky.dev'])
      expect(requested_hosts('lat_lon' => '48.1351,11.5820', 'data_source' => 'auto')).to eq(['api.brightsky.dev'])
    end

    it 'asks Open-Meteo outside Europe when Auto' do
      expect(requested_hosts('lat_lon' => '40.7128,-74.0060')).to eq(['api.open-meteo.com'])
      expect(requested_hosts('lat_lon' => '64.1466,-21.9426')).to eq(['api.open-meteo.com']) # Reykjavik
    end

    it 'follows an explicit choice anywhere' do
      expect(requested_hosts('lat_lon' => '40.7128,-74.0060', 'data_source' => 'dwd')).to eq(['api.brightsky.dev'])
      expect(requested_hosts('lat_lon' => '48.1351,11.5820', 'data_source' => 'open-meteo')).to eq(['api.open-meteo.com'])
    end

    it "sends Open-Meteo the user's time zone and eight days" do
      url = trmnl.transform(mocks:, custom_fields: { 'lat_lon' => '40.7128,-74.0060' }).requests.first[:url]
      expect(url).to include('latitude=40.7128', 'longitude=-74.0060', 'forecast_days=8', 'timezone=Europe%2FBerlin')
    end

    it 'sends Bright Sky the same location and an 8-day window' do
      url = trmnl.transform(mocks:, custom_fields: { 'lat_lon' => '48.1351,11.5820' }).requests.first[:url]
      expect(url).to include('lat=48.1351', 'lon=11.5820', 'tz=Europe%2FBerlin', 'date=', 'last_date=')
    end
  end

  # French labels are the longest ("100 % de risque de précip."): every view and orientation still fits.
  describe 'in French' do
    let(:custom_fields) { { 'lat_lon' => '52.5200,13.4050', 'language' => 'fr', 'show_uv' => 'true' } }

    %w[full half_horizontal half_vertical quadrant].each do |view|
      it "draws the #{view} view" do
        %w[og_plus v2].each do |device|
          [nil, :portrait].each do |orientation|
            args = { view:, device:, mocks:, custom_fields: }
            args[:orientation] = orientation if orientation
            screen = trmnl.render(**args)
            expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
            expect(screen.text).to match(/MAX|Lun|Mar|Mer|Jeu|Ven|Sam|Dim/)
          end
        end
      end
    end

    # "Peu nuageux" (partly cloudy at night) is the longest French condition next to the current temperature.
    context 'at night with some clouds' do
      let(:brightsky) do
        fixture('brightsky.json').tap { |data| data['weather'].each { it['icon'] = 'partly-cloudy-night' } }
      end

      %w[full half_horizontal half_vertical quadrant].each do |view|
        it "fits the condition in the #{view} view" do
          %w[og_plus v2].each do |device|
            [nil, :portrait].each do |orientation|
              args = { view:, device:, mocks:, custom_fields: }
              args[:orientation] = orientation if orientation
              screen = trmnl.render(**args)
              expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
            end
          end
        end
      end

      it 'names the condition in the full view' do
        expect(trmnl.render(view: 'full', device: 'og_plus', mocks:, custom_fields:).text).to include('Peu nuageux')
      end
    end
  end

  # Language "Auto" follows the TRMNL account; a language without a translation gets English.
  it 'follows the account language' do
    { 'da' => 'HØJEST', 'de' => 'HOCH', 'fr' => 'MAX', 'sv' => 'HIGH' }.each do |locale, label|
      screen = trmnl.render(view: 'full', device: 'og_plus', mocks:, variables: { 'trmnl' => { 'user' => { 'locale' => locale } } },
                            custom_fields: { 'lat_lon' => '52.5200,13.4050', 'language' => 'auto' })
      expect(screen.text).to include(label)
    end
  end

  # New York on Open-Meteo: every view, both source labels, the 7-day curve.
  context 'with Open-Meteo (New York)' do
    let(:custom_fields) { { 'lat_lon' => '40.7128,-74.0060' } }

    it 'condenses to the same 7-day shape' do
      data = trmnl.transform(mocks:, custom_fields:).data
      expect(data['days'].size).to eq(7)
      expect(data['source']).to eq('open-meteo')
    end

    %w[full half_horizontal half_vertical quadrant].each do |view|
      it "draws the #{view} view with the Open-Meteo credit" do
        screen = trmnl.render(view:, device: 'og_plus', mocks:, custom_fields:)
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        expect(screen.text).to include('Open-Meteo')
      end
    end

    it 'draws the portrait list and column designs' do
      %w[og_plus v2].each do |device|
        screen = trmnl.render(view: 'half_vertical', device:, orientation: :portrait, mocks:, custom_fields:)
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
      end
    end
  end

  # The weather service fails: the screen names it, so the plugin is not blamed. Open-Meteo's usual failure is 429,
  # because every TRMNL device shares its rate limit; the body can be JSON, plain text or nothing.
  describe 'no forecast' do
    let(:busy) { { status: 429, json: { 'error' => true, 'reason' => 'Minutely API request limit exceeded' } } }
    let(:new_york) { { 'lat_lon' => '40.7128,-74.0060' } }

    it 'names the source that was asked' do
      { new_york => 'open-meteo', { 'lat_lon' => '52.5200,13.4050' } => 'dwd',
        { 'lat_lon' => '52.5200,13.4050', 'data_source' => 'open-meteo' } => 'open-meteo' }.each do |fields, source|
        data = trmnl.transform(mocks: { '*' => busy }, custom_fields: fields).data
        expect([data['days'], data['source']]).to eq([[], source])
      end
    end

    %w[full half_horizontal half_vertical quadrant].each do |view|
      it "says Open-Meteo is busy in the #{view} view, with where to report a problem" do
        screen = trmnl.render(view:, device: 'og_plus', mocks: { '*' => busy }, custom_fields: new_york)
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        expect(screen.text).to include('Open-Meteo is busy', 'github.com/samumatic/trmnl-weather-curve')
      end
    end

    it 'names the DWD when Bright Sky is down, in every language' do
      { 'en' => 'No forecast from Bright Sky (DWD)', 'de' => 'Keine Vorhersage von Bright Sky (DWD)',
        'fr' => 'Aucune prévision de Bright Sky (DWD)', 'da' => 'Ingen prognose fra Bright Sky (DWD)' }.each do |language, title|
        screen = trmnl.render(view: 'full', device: 'og_plus', mocks: { '*' => { status: 503, body: '' } },
                              custom_fields: { 'lat_lon' => '52.5200,13.4050', 'language' => language })
        expect(screen.text).to include(title)
      end
    end
  end

  # The polled service fails: the transform asks MET Norway instead, which limits each app rather than each IP
  # address. If that fails too, the last forecast stays up for 12 hours.
  describe 'backup' do
    let(:busy) { { status: 429, json: { 'error' => true, 'reason' => 'Minutely API request limit exceeded' } } }
    let(:no_station) { { status: 404, json: { 'detail' => 'No sources match your criteria' } } }
    let(:met_norway) { fixture('met-norway.json') }
    let(:new_york) { { 'lat_lon' => '40.7128,-74.0060' } }
    let(:mocks) do
      { 'https://api.open-meteo.com/*' => busy, 'https://api.brightsky.dev/*' => no_station,
        'https://api.met.no/*' => { json: met_norway } }
    end

    it 'asks MET Norway when Open-Meteo is busy, naming the app, with at most 4 decimals' do
      run = trmnl.transform(mocks:, custom_fields: { 'lat_lon' => '40.712776,-74.005974' })
      expect(run.data['source']).to eq('met-norway')
      expect(run.data['days'].size).to eq(7)
      expect(run.data['days'].map { it['high'] }).to all(be_a(Numeric))
      met = run.requests.find { URI(it[:url]).host == 'api.met.no' }
      expect(met[:url]).to end_with('/locationforecast/2.0/complete?lat=40.7128&lon=-74.0060')
      agent = met[:headers].find { |name, _| name.to_s.casecmp?('user-agent') }&.last
      expect(Array(agent).join).to include('trmnl-weather-curve', 'github.com/samumatic/trmnl-weather-curve')
    end

    it 'asks MET Norway when Bright Sky has no station near the place' do
      data = trmnl.transform(mocks:, custom_fields: new_york.merge('data_source' => 'dwd')).data
      expect([data['source'], data['days'].size]).to eq(['met-norway', 7])
    end

    it "starts at today in the evening, when MET Norway's forecast holds only its last hours" do
      met_norway['properties']['timeseries'].shift(10) # From 19:00 UTC, 20:00 in Berlin.
      days = trmnl.transform(mocks:, custom_fields: new_york, now: Time.utc(2026, 12, 13, 19, 30)).data['days']
      expect([days.size, days[0]['date']]).to eq([7, '2026-12-13'])
    end

    it 'does not ask MET Norway when the polled service answers' do
      hosts = trmnl.transform(mocks: { 'https://api.open-meteo.com/*' => { json: fixture('open-meteo.json') } },
                              custom_fields: new_york).requests.map { URI(it[:url]).host }
      expect(hosts).to eq(['api.open-meteo.com'])
    end

    it 'has no chance of rain outside the Nordics, and uses it where MET Norway has one' do
      expect(trmnl.transform(mocks:, custom_fields: new_york).data['days'].map { it['rain'] }.uniq).to eq([nil])
      met_norway['properties']['timeseries'].each do |entry|
        %w[next_1_hours next_6_hours].each { entry['data'].dig(it, 'details')&.store('probability_of_precipitation', 40.0) }
      end
      expect(trmnl.transform(mocks:, custom_fields: new_york).data['days'].map { it['rain'] }.uniq).to eq([40.0])
    end

    # At a dry hour of the fixture: the condition "Rain" would look like a rain label.
    %w[full half_horizontal half_vertical quadrant].each do |view|
      it "draws the #{view} view with the MET Norway credit and no rain" do
        screen = trmnl.render(view:, device: 'og_plus', mocks:, custom_fields: new_york, now: Time.utc(2026, 12, 13, 9, 30))
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        expect(screen.text).to include('MET Norway')
        expect(screen.text).not_to match(/RAIN|PRECIP|chance of|null|NaN/i)
      end
    end

    context 'when MET Norway fails too' do
      let(:mocks) { { 'https://api.open-meteo.com/*' => busy, 'https://api.brightsky.dev/*' => no_station, '*' => busy } }
      # The last good forecast: Open-Meteo's New York, updated at 22:00 on its first day in the user's zone (Berlin).
      let(:last) do
        data = trmnl.transform(mocks: { '*' => { json: fixture('open-meteo.json') } }, custom_fields: new_york).data
        data.merge('updated' => "#{data['days'][0]['date']}T22:00:00+02:00")
      end
      let(:updated) { Time.parse(last['updated']) }

      def refresh(now) = trmnl.transform(mocks:, custom_fields: new_york, previous_merge_variables: last, now:).data

      it 'keeps the last forecast for 12 hours, without past days' do
        expect(refresh(updated + 3600)['days']).to eq(last['days'])
        later = refresh(updated + 11 * 3600)
        expect(later['days']).to eq(last['days'].drop(1))
        expect(later.values_at('source', 'updated', 'now')).to eq(last.values_at('source', 'updated', 'now'))
      end

      it 'says the service is busy once the last forecast is older' do
        expect(refresh(updated + 13 * 3600).values_at('days', 'source')).to eq([[], 'open-meteo'])
      end

      it 'draws 6 kept days in every view' do
        %w[full half_horizontal half_vertical quadrant].each do |view|
          screen = trmnl.render(view:, device: 'og_plus', mocks:, custom_fields: new_york,
                                previous_merge_variables: last, now: updated + 11 * 3600)
          expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        end
      end

      it 'says when no DWD station is near, in every language' do
        { 'en' => 'No DWD station near you', 'de' => 'Keine DWD-Station in der Nähe',
          'fr' => 'Aucune station DWD à proximité', 'da' => 'Ingen DWD-station i nærheden' }.each do |language, title|
          screen = trmnl.render(view: 'full', device: 'og_plus', mocks:,
                                custom_fields: new_york.merge('data_source' => 'dwd', 'language' => language))
          expect(screen).to have_no_problems.and(have_no_leaked_text)
          expect(screen.text).to include(title, 'Data source')
        end
      end
    end
  end

  # Optional UV index (show_uv): Open-Meteo only, so in Europe it is a second, small request.
  describe 'UV index' do
    let(:open_meteo_uv) { fixture('open-meteo-with-uv.json') } # the New York forecast plus daily=uv_index_max
    let(:uv_only) { fixture('open-meteo-uv.json') }            # the answer to the DWD's second request
    # Open-Meteo answers by what is asked: the UV-only request (no hourly) or the forecast.
    let(:uv_mocks) do
      forecast = ->(request) { { json: request[:url].include?('hourly=') ? open_meteo_uv : uv_only } }
      { 'https://api.brightsky.dev/*' => { json: brightsky }, 'https://api.open-meteo.com/*' => forecast }
    end
    let(:berlin) { { 'lat_lon' => '52.5200,13.4050' } }
    let(:new_york) { { 'lat_lon' => '40.7128,-74.0060' } }
    let(:forecast_url) do
      'https://api.open-meteo.com/v1/forecast?latitude=40.7128&longitude=-74.0060&hourly=temperature_2m,' \
        'precipitation_probability,precipitation,weather_code,is_day&current=temperature_2m,weather_code,is_day' \
        '&timezone=Europe%2FBerlin&forecast_days=8'
    end

    it 'leaves both URLs exactly as before when off, or never set' do
      [{}, { 'show_uv' => 'false' }, { 'show_uv' => '' }].each do |extra|
        urls = trmnl.transform(mocks:, custom_fields: new_york.merge(extra)).requests.map { it[:url] }
        expect(urls).to eq([forecast_url])

        urls = trmnl.transform(mocks:, custom_fields: berlin.merge(extra)).requests.map { it[:url] }
        expect(urls.size).to eq(1)
        expect(urls.first).to match(
          %r{\Ahttps://api\.brightsky\.dev/weather\?lat=52\.5200&lon=13\.4050&tz=Europe%2FBerlin&date=[\d-]+&last_date=[\d-]+\z}
        )
      end
    end

    it 'adds daily=uv_index_max to the single Open-Meteo request' do
      urls = trmnl.transform(mocks: uv_mocks, custom_fields: new_york.merge('show_uv' => 'true')).requests.map { it[:url] }
      expect(urls).to eq(["#{forecast_url}&daily=uv_index_max"])
    end

    it 'asks Open-Meteo for the UV index only, after the DWD' do
      urls = trmnl.transform(mocks: uv_mocks, custom_fields: berlin.merge('show_uv' => 'true')).requests.map { it[:url] }
      expect(urls.size).to eq(2)
      expect(urls.first).to start_with('https://api.brightsky.dev/weather?')
      expect(urls.last).to eq('https://api.open-meteo.com/v1/forecast?latitude=52.5200&longitude=13.4050' \
                              '&daily=uv_index_max&timezone=Europe%2FBerlin&forecast_days=8')
    end

    it 'rounds the UV index per day with Open-Meteo' do
      data = trmnl.transform(mocks: uv_mocks, custom_fields: new_york.merge('show_uv' => 'true')).data
      expect(data['source']).to eq('open-meteo')
      expect(data['days'].first(3).map { [it['date'], it['uv']] }).to eq([['2026-10-19', 4], ['2026-10-20', 5], ['2026-10-21', 1]])
    end

    it 'matches the DWD days with the UV index of the same date' do
      data = trmnl.transform(mocks: uv_mocks, custom_fields: berlin.merge('show_uv' => 'true')).data
      expect(data['source']).to eq('dwd')
      expect(data['days'].size).to eq(7)
      expect(data['days'].first(3).map { [it['date'], it['uv']] }).to eq([['2026-10-09', 3], ['2026-10-10', 4], ['2026-10-11', 6]])
    end

    it 'has no UV index (and still a forecast) when the second request fails' do
      failing = uv_mocks.merge('https://api.open-meteo.com/*' => { status: 500, body: 'down' })
      data = trmnl.transform(mocks: failing, custom_fields: berlin.merge('show_uv' => 'true')).data
      expect(data['days'].size).to eq(7)
      expect(data['days'].map { it['uv'] }.uniq).to eq([nil])
    end

    it 'has no UV index without show_uv (the DWD has none)' do
      expect(trmnl.transform(mocks:, custom_fields: berlin).data['days'].map { it['uv'] }.uniq).to eq([nil])
    end

    %w[full half_horizontal half_vertical quadrant].each do |view|
      it "draws the #{view} view with UV from either source, only when it is on" do
        [new_york, berlin].each do |fields|
          on = trmnl.render(view:, device: 'og_plus', mocks: uv_mocks, custom_fields: fields.merge('show_uv' => 'true'))
          expect(on).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
          expect(on.text).not_to match(/null|NaN/)
          off = trmnl.render(view:, device: 'og_plus', mocks: uv_mocks, custom_fields: fields)
          expect(off.text).not_to match(/UV\d/)
        end
      end
    end

    it 'shows UV in the designs with a stats block, in every language' do
      %w[en de fr da].each do |language|
        fields = berlin.merge('show_uv' => 'true', 'language' => language)
        %w[full half_vertical quadrant].each do |view|
          expect(trmnl.render(view:, device: 'og_plus', mocks: uv_mocks, custom_fields: fields).text).to match(/UV\d/)
        end
      end
    end

    it 'draws the TRMNL X and portrait designs with UV' do
      %w[og_plus v2].each do |device|
        [nil, :portrait].each do |orientation|
          %w[full half_vertical].each do |view|
            args = { view:, device:, mocks: uv_mocks, custom_fields: berlin.merge('show_uv' => 'true') }
            args[:orientation] = orientation if orientation
            expect(trmnl.render(**args)).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
          end
        end
      end
    end

    [0.0, 1.0, 2.0].each do |index|
      it "shows UV at index #{index.to_i}, below 3" do
        low = uv_only.merge('daily' => uv_only['daily'].merge('uv_index_max' => [index] * 18))
        mocks = uv_mocks.merge('https://api.open-meteo.com/*' => { json: low })
        screen = trmnl.render(view: 'full', device: 'og_plus', mocks:, custom_fields: berlin.merge('show_uv' => 'true'))
        expect(screen.text).to match(/UV#{index.to_i}/)
      end
    end

    it 'shows no UV when the UV request failed (uv is null)' do
      failing = uv_mocks.merge('https://api.open-meteo.com/*' => { status: 500, body: 'down' })
      screen = trmnl.render(view: 'full', device: 'og_plus', mocks: failing, custom_fields: berlin.merge('show_uv' => 'true'))
      expect(screen.text).not_to match(/UV\d/)
    end
  end

  # Plugin name in the footer (show_name): on by default, hidden when turned off; the Open-Meteo credit stays.
  describe 'plugin name' do
    let(:berlin) { { 'lat_lon' => '52.5200,13.4050' } }
    let(:new_york) { { 'lat_lon' => '40.7128,-74.0060', 'location_name' => 'New York' } }

    %w[full half_vertical quadrant].each do |view|
      it "shows the name in the #{view} view when on, or never set" do
        [{}, { 'show_name' => 'true' }].each do |extra|
          screen = trmnl.render(view:, device: 'og_plus', mocks:, custom_fields: berlin.merge(extra))
          expect(screen.text).to include('Weather Curve')
        end
      end

      it "hides the name in the #{view} view when off" do
        screen = trmnl.render(view:, device: 'og_plus', mocks:, custom_fields: berlin.merge('show_name' => 'false'))
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        expect(screen.text).not_to include('Weather Curve')
      end

      it "keeps the Open-Meteo credit in the #{view} view when the name is off" do
        screen = trmnl.render(view:, device: 'og_plus', mocks:, custom_fields: new_york.merge('show_name' => 'false'))
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        expect(screen.text).not_to include('Weather Curve')
        expect(screen.text).to include('Open-Meteo')
      end
    end

    it 'hides the name in the TRMNL X and portrait designs' do
      %w[og_plus v2].each do |device|
        [nil, :portrait].each do |orientation|
          %w[full half_vertical].each do |view|
            args = { view:, device:, mocks:, custom_fields: berlin.merge('show_name' => 'false') }
            args[:orientation] = orientation if orientation
            screen = trmnl.render(**args)
            expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
            expect(screen.text).not_to include('Weather Curve')
          end
        end
      end
    end
  end

  # A DWD station outside Europe has no rain fields at all: no rain is drawn, and no "0 %".
  context 'with a forecast without rain data' do
    let(:brightsky) do
      fixture('brightsky.json').tap do |data|
        data['weather'].each { it.merge!('precipitation' => nil, 'precipitation_probability' => nil, 'precipitation_probability_6h' => nil) }
      end
    end
    let(:custom_fields) { { 'lat_lon' => '52.5200,13.4050', 'data_source' => 'dwd' } }

    it 'reports no chance of rain' do
      days = trmnl.transform(mocks:, custom_fields:).data['days']
      expect(days.map { it['rain'] }.uniq).to eq([nil])
    end

    %w[full half_horizontal half_vertical quadrant].each do |view|
      it "draws the #{view} view without rain" do
        screen = trmnl.render(view:, device: 'og_plus', mocks:, custom_fields:)
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        expect(screen.text).not_to match(/REGEN|RAIN|PRECIP|PRÉCIP|PLUIE|chance of|null/i)
      end
    end

    it 'draws the portrait list and column designs without rain' do
      %w[og_plus v2].each do |device|
        screen = trmnl.render(view: 'half_vertical', device:, orientation: :portrait, mocks:, custom_fields:)
        expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
        expect(screen.text).not_to match(/null|NaN/)
      end
    end
  end

  # A merged 2x3 cell of a custom 3x3 mashup on TRMNL X: full width, about two thirds of the height.
  # Simulated by shrinking the view, since trmnlp has no custom mashups.
  describe 'wide slots' do
    let(:cell) { '<style>.view { height: 65% !important; width: 100% !important; flex: none !important; }</style>' }

    def design(screen) = screen.evaluate("document.querySelector('svg[data-dwd-view]').getAttribute('data-drawn')")

    it 'widens the full design in a custom 2x3 cell instead of letterboxing it' do
      screen = trmnl.render(view: 'full', device: 'v2', mocks:, custom_fields:, head: cell)
      expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
      name, width, height = design(screen).split.then { [it[0], it[1].to_i, it[2].to_i] }
      expect([name, height]).to eq(['full', 480])
      expect(width).to be > 900
      expect(screen.text).to include('HIGH', 'LOW', 'TOMORROW')
    end

    it 'keeps the full design 800 wide on TRMNL OG and TRMNL X' do
      expect(design(trmnl.render(view: 'full', device: 'og_plus', mocks:, custom_fields:))).to eq('full 800 480')
      expect(design(trmnl.render(view: 'full', device: 'v2', mocks:, custom_fields:))).to eq('full 800 600')
    end

    # Issue #5: a TRMNL OG mashup's half horizontal slot measured over 0.6 of the screen height and got the
    # full design letterboxed (1200 x 480 in a 780 x 300 slot). Flatter than 5:2 is never widened.
    it 'keeps the wide design in a flat half horizontal slot on TRMNL OG' do
      flat = '<style>.view { height: 300px !important; width: 100% !important; flex: none !important; }</style>'
      screen = trmnl.render(view: 'half_horizontal', device: 'og_plus', mocks:, custom_fields:, head: flat)
      expect(design(screen)).to start_with('wide 800 ')
    end
  end

  # Every view in slots of any shape (1:3 to 4:1, CSS or device pixels), whatever share of the screen the renderer
  # reports: the design picked must fill at least 80 % of the slot's width or height (issue #5 filled 72 %).
  # trmnlp has no mashups, so the layout picker (dwdPlan) is asked directly; the drawings below check real slots.
  describe 'any slot shape' do
    let(:sweep) do
      <<~JS
        (() => {
          const bad = [];
          for (const view of ['full', 'half_horizontal', 'half_vertical', 'quadrant'])
            for (const w of [200, 300, 390, 520, 780, 1040, 1400, 1872])
              for (let a = 0.3; a <= 4.0001; a += 0.05) {
                const h = w / a;
                for (const rw of [0, 0.25, 0.33, 0.5, 0.67, 0.9, 1])
                  for (const rh of [0, 0.25, 0.33, 0.5, 0.6, 0.67, 0.8, 1]) {
                    const [name, dw, dh] = dwdPlan(view, w, h, { w: rw, h: rh });
                    const fill = Math.min(a / (dw / dh), (dw / dh) / a);
                    if (fill < 0.8) bad.push(`${view} ${Math.round(w)}x${Math.round(h)} at ${rw}/${rh} of the screen: ` +
                      `${name} ${Math.round(dw)}x${Math.round(dh)}, ${Math.round(fill * 100)} %`);
                  }
              }
          return bad;
        })()
      JS
    end

    it 'fills at least 80 % of every slot shape in every view' do
      bad = trmnl.render(view: 'full', device: 'og_plus', mocks:, custom_fields:).evaluate(sweep)
      expect(bad.first(20)).to eq([]), "#{bad.size} slot shapes letterboxed, e.g.:\n#{bad.first(20).join("\n")}"
    end

    # The same picks drawn: real TRMNL slot sizes, also with the slot reported as most of the screen.
    {
      'OG half horizontal' => ['half_horizontal', 'og_plus', 780, 225], 'OG half vertical' => ['half_vertical', 'og_plus', 385, 460],
      'OG quadrant' => ['quadrant', 'og_plus', 385, 225], 'X half horizontal' => ['half_horizontal', 'v2', 1852, 675],
      'X half vertical' => ['half_vertical', 'v2', 909, 1384], 'X quadrant' => ['quadrant', 'v2', 909, 675],
      'custom flat row' => ['quadrant', 'v2', 1852, 450]
    }.each do |name, (view, device, w, h)|
      it "fills the #{name} slot, whatever share of the screen it reports" do
        slot = "<style>.view { width: #{w}px !important; height: #{h}px !important; flex: none !important; }</style>"
        [nil, ".screen { width: #{w}px !important; height: #{h}px !important; }"].each do |screen_css|
          head = screen_css ? slot.sub('</style>', "#{screen_css}</style>") : slot
          screen = trmnl.render(view:, device:, mocks:, custom_fields:, head:)
          expect(screen).to have_no_problems.and(have_no_leaked_text).and(have_no_overlapping_text)
          _, dw, dh = screen.evaluate("document.querySelector('svg[data-dwd-view]').getAttribute('data-drawn')").split.map(&:to_f)
          fill = [w.fdiv(h) / dw.fdiv(dh), dw.fdiv(dh) / w.fdiv(h)].min
          expect(fill).to be >= 0.8, "#{name} #{screen_css ? 'as the whole screen' : ''}: #{dw}x#{dh} in #{w}x#{h}"
        end
      end
    end
  end
end
