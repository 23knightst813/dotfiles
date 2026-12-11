pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.utils

Singleton {
    id: root

    property string city
    property string loc
    property var cc
    property list<var> forecast
    property list<var> hourlyForecast

    property bool locationRequestPending: false
    property double ipApiBlockedUntil: 0
    property bool citiesLoaded: false
    property string pendingCoords
    property string lastActiveConnection: ""
    property bool wifiScanHandled: false
    property var activeBeaconXhr: null
    property var beaconTimeoutCallback: null

    readonly property string icon: cc ? Icons.getWeatherIcon(cc.weatherCode) : "cloud_alert"
    readonly property string description: cc ? getWeatherCondition(cc.weatherCode) : Tr.tr("No weather")
    readonly property string temp: formatTemp(cc?.tempC)
    readonly property string feelsLike: formatTemp(cc?.feelsLikeC)
    readonly property int humidity: cc?.humidity ?? 0
    readonly property real windSpeed: cc?.windSpeed ?? 0
    readonly property string sunrise: cc ? Tr.formatDateTime(new Date(cc.sunrise), Units.twelveHourClock ? "h:mm A" : "h:mm") : "--:--"
    readonly property string sunset: cc ? Tr.formatDateTime(new Date(cc.sunset), Units.twelveHourClock ? "h:mm A" : "h:mm") : "--:--"

    readonly property var cachedCities: new Map()

    function formatTemp(temp: var, compact = false): string {
        const unit = GlobalConfig.services.weatherUnits;
        const value = temp !== undefined ? Math.round(Units.toTemperature(temp, unit)) : "--";
        return Units.formatTemp(value, unit, compact);
    }

    function reload(force = false): void {
        const configLocation = GlobalConfig.services.weatherLocation;

        if (configLocation) {
            if (configLocation.indexOf(",") !== -1 && !isNaN(parseFloat(configLocation.split(",")[0]))) {
                loc = configLocation;
                fetchCityFromCoords(configLocation);
            } else {
                fetchCoordsFromCity(configLocation);
            }
        } else if ((force || !loc || timer.elapsed() > 900) && !locationRequestPending) {
            locationRequestPending = true;
            locateViaWifi();
        }
    }

    function parseWifiAps(output: string): var {
        if (!output)
            return [];

        const placeholder = "\x00";
        const byBssid = new Map();
        const macRe = /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/;

        for (const rawLine of output.trim().split("\n")) {
            if (!rawLine)
                continue;

            const parts = rawLine.replace(/\\:/g, placeholder).split(":");
            if (parts.length < 4)
                continue;

            const bssid = parts[0].replace(/\x00/g, ":").trim().toLowerCase();
            if (!macRe.test(bssid) || bssid === "00:00:00:00:00:00")
                continue;

            // Skip multicast MACs
            if ((parseInt(bssid.slice(0, 2), 16) & 0x01) !== 0)
                continue;

            const ssid = parts.slice(3).join(":").replace(/\x00/g, ":").trim();
            if (ssid.toLowerCase().endsWith("_nomap"))
                continue;

            const signal = parseInt(parts[1], 10);
            if (!Number.isFinite(signal))
                continue;

            const dbm = Math.round(signal / 2) - 100;
            const channel = parseInt(parts[2], 10);
            const existing = byBssid.get(bssid);
            if (!existing || dbm > existing.signalStrength) {
                const entry = {
                    macAddress: bssid,
                    signalStrength: dbm
                };
                if (Number.isFinite(channel) && channel > 0)
                    entry.channel = channel;
                byBssid.set(bssid, entry);
            }
        }

        const aps = Array.from(byBssid.values());
        aps.sort((a, b) => b.signalStrength - a.signalStrength);
        return aps.slice(0, 30);
    }

    function locateViaWifi(): void {
        if (wifiScanProc.running) {
            locateViaIp();
            return;
        }

        wifiScanHandled = false;
        wifiScanProc.running = true;
    }

    function queryBeaconDb(aps: var): void {
        const xhr = new XMLHttpRequest();
        activeBeaconXhr = xhr;
        let settled = false;

        const fallback = reason => {
            if (settled)
                return;
            settled = true;
            beaconTimeoutTimer.stop();
            beaconTimeoutCallback = null;
            if (activeBeaconXhr === xhr)
                activeBeaconXhr = null;
            console.info(lc, `Wi-Fi geolocation unavailable (${reason}), falling back to IP lookup`);
            locateViaIp();
        };

        beaconTimeoutCallback = () => {
            if (settled)
                return;
            try {
                xhr.abort();
            } catch (e) {}
            fallback("timeout");
        };

        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || settled)
                return;

            settled = true;
            beaconTimeoutTimer.stop();
            beaconTimeoutCallback = null;
            if (activeBeaconXhr === xhr)
                activeBeaconXhr = null;

            // Protect against stale responses overwriting a manually-set location
            if (GlobalConfig.services.weatherLocation) {
                locationRequestPending = false;
                return;
            }

            if (xhr.status !== 200) {
                console.info(lc, `BeaconDB lookup failed (HTTP ${xhr.status}), falling back to IP lookup`);
                locateViaIp();
                return;
            }

            let response;
            try {
                response = JSON.parse(xhr.responseText);
            } catch (error) {
                console.warn(lc, `Unable to parse response from BeaconDB: ${error}`);
                locateViaIp();
                return;
            }

            const lat = Number(response?.location?.lat);
            const lon = Number(response?.location?.lng);
            if (!Number.isFinite(lat) || !Number.isFinite(lon)) {
                console.warn(lc, "BeaconDB response missing valid coordinates");
                locateViaIp();
                return;
            }

            locationRequestPending = false;
            timer.restart();

            const newLoc = `${lat.toFixed(3)},${lon.toFixed(3)}`;
            fetchCityFromCoords(newLoc);
            if (loc === newLoc)
                fetchWeatherData();
            else
                loc = newLoc;
        };

        xhr.open("POST", "https://api.beacondb.net/v1/geolocate");
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.setRequestHeader("User-Agent", `caelestia-shell/${CUtils.version} (+https://github.com/caelestia-dots/shell)`);
        beaconTimeoutTimer.restart();
        xhr.send(JSON.stringify({
            considerIp: false,
            wifiAccessPoints: aps
        }));
    }

    function locateViaIp(): void {
        if (Date.now() < ipApiBlockedUntil) {
            locationRequestPending = false;
            return;
        }

        Requests.get("http://ip-api.com/json?fields=status,message,city,lat,lon", (text, metadata) => {
            locationRequestPending = false;
            recordIpApiRateLimit(metadata);

            // Protect against stale responses overwriting the manually-set location,
            // in case the config was updated while this request was in-flight.
            if (GlobalConfig.services.weatherLocation)
                return;

            let response;
            try {
                response = JSON.parse(text);
            } catch (error) {
                console.warn(lc, `Unable to parse response from ip-api: ${error}`);
                return;
            }

            const lat = Number(response.lat);
            const lon = Number(response.lon);

            if (response.status !== "success" || !Number.isFinite(lat) || !Number.isFinite(lon)) {
                console.warn(lc, `ip-api lookup failed: ${response.message ?? "invalid response"}`);
                return;
            }

            city = fixCityName(response.city ?? "");
            timer.restart();
            const newLoc = `${lat},${lon}`;
            if (loc === newLoc)
                fetchWeatherData();
            else
                loc = newLoc;
        }, (error, metadata) => {
            locationRequestPending = false;

            if (!recordIpApiRateLimit(metadata))
                console.warn(lc, `ip-api request failed: ${error}`);
        });
    }

    function recordIpApiRateLimit(metadata: var): bool {
        const remainingHeader = metadata?.headers?.["x-rl"];
        const exhausted = remainingHeader !== undefined && Number(remainingHeader) === 0;

        if (metadata?.statusCode !== 429 && !exhausted)
            return false;

        const ttlHeader = metadata?.headers?.["x-ttl"];
        const ttl = Number(ttlHeader);

        const delaySeconds = Number.isFinite(ttl) ? Math.max(1, Math.ceil(ttl) + 1) : 61;

        const delayMs = delaySeconds * 1000;
        ipApiBlockedUntil = Date.now() + delayMs;
        ipApiRetryTimer.interval = delayMs;
        ipApiRetryTimer.restart();

        return true;
    }

    function fixCityName(cityName: string): string {
        if (!cityName)
            return "";
        const mapping = {
            // Polish
            "Poznan": "Poznań",
            "Wroclaw": "Wrocław",
            "Krakow": "Kraków",
            "Gdansk": "Gdańsk",
            "Lodz": "Łódź",
            "Rzeszow": "Rzeszów",
            "Torun": "Toruń",
            "Bialystok": "Białystok",
            "Czestochowa": "Częstochowa",
            "Plock": "Płock",
            "Ruda Slaska": "Ruda Śląska",
            "Dabrowa Gornicza": "Dąbrowa Górnicza",
            "Elblag": "Elbląg",
            "Gorzow Wielkopolski": "Gorzów Wielkopolski",
            "Zielona Gora": "Zielona Góra",
            "Slupsk": "Słupsk",

            // German
            "Munchen": "München",
            "Koln": "Köln",
            "Dusseldorf": "Düsseldorf",
            "Nurnberg": "Nürnberg",

            // French & Spanish & Portuguese
            "Sao Paulo": "São Paulo",
            "Montreal": "Montréal",
            "Quebec": "Québec",
            "Bogota": "Bogotá",
            "Medellin": "Medellín",
            "Cordoba": "Córdoba",

            // Turkish
            "Istanbul": "İstanbul",
            "Izmir": "İzmir",

            // Scandinavian & others
            "Malmo": "Malmö",
            "Goteborg": "Göteborg",
            "Zurich": "Zürich",
            "Geneve": "Genève"
        };
        return mapping[cityName] || cityName;
    }

    function cityCacheKey(coords: string): string {
        const parts = coords.split(",").map(s => Number(s.trim()));
        if (parts.length === 2 && Number.isFinite(parts[0]) && Number.isFinite(parts[1]))
            return `${parts[0].toFixed(2)},${parts[1].toFixed(2)}`;
        return coords;
    }

    function cacheCity(coords: string, cityName: string): void {
        cachedCities.set(cityCacheKey(coords), cityName);
        citiesSaveTimer.restart();
    }

    function fetchCityFromCoords(coords: string): void {
        const key = cityCacheKey(coords);
        if (cachedCities.has(key)) {
            city = cachedCities.get(key);
            return;
        }
        if (cachedCities.has(coords)) {
            city = cachedCities.get(coords);
            return;
        }

        // Defer until cache is loaded
        if (!citiesLoaded) {
            pendingCoords = coords;
            return;
        }

        const [lat, lon] = coords.split(",").map(s => s.trim());
        const lang = Tr.locale.name.split("_")[0] || "en";

        const nominatimUrl = `https://nominatim.openstreetmap.org/reverse?lat=${lat}&lon=${lon}&format=jsonv2&accept-language=${lang}`;
        const nominatimHeaders = {
            "User-Agent": `caelestia-shell/${CUtils.version} (+https://github.com/caelestia-dots/shell)`
        };

        Requests.get(nominatimUrl, text => {
            let addr;
            try {
                addr = JSON.parse(text).address;
            } catch (error) {
                console.warn(lc, `Unable to parse response from nominatim: ${error}`);
                if (!city)
                    city = Tr.trCtx("Unknown city", "weather location unavailable");
                return;
            }

            if (addr) {
                const geoCity = addr.city || addr.town || addr.village || addr.hamlet || addr.municipality || addr.suburb || addr.county;
                if (geoCity) {
                    city = fixCityName(geoCity);
                    cacheCity(key, city);
                    return;
                }
            }

            console.warn(lc, "No locality in nominatim response");
            if (!city)
                city = Tr.trCtx("Unknown city", "weather location unavailable");
        }, error => {
            console.warn(lc, `Nominatim request failed: ${error}`);
            if (!city)
                city = Tr.trCtx("Unknown city", "weather location unavailable");
        }, nominatimHeaders);
    }

    function fetchCoordsFromCity(cityName: string): void {
        const lang = Tr.locale.name.split("_")[0] || "en";
        const url = `https://geocoding-api.open-meteo.com/v1/search?name=${encodeURIComponent(cityName)}&count=1&language=${lang}&format=json`;

        Requests.get(url, text => {
            const json = JSON.parse(text);
            if (json.results && json.results.length > 0) {
                const result = json.results[0];
                loc = result.latitude + "," + result.longitude;
                city = fixCityName(result.name);
            } else {
                loc = "";
                reload();
            }
        });
    }

    function fetchWeatherData(): void {
        const url = getWeatherUrl();
        if (url === "")
            return;

        Requests.get(url, text => {
            const json = JSON.parse(text);
            if (!json.current || !json.daily)
                return;

            cc = {
                weatherCode: json.current.weather_code,
                tempC: json.current.temperature_2m,
                feelsLikeC: json.current.apparent_temperature,
                humidity: json.current.relative_humidity_2m,
                windSpeed: json.current.wind_speed_10m,
                isDay: json.current.is_day,
                sunrise: json.daily.sunrise[0].replace("T", " "),
                sunset: json.daily.sunset[0].replace("T", " ")
            };

            const forecastList = [];
            for (let i = 0; i < json.daily.time.length; i++)
                forecastList.push({
                    date: json.daily.time[i].replace(/-/g, "/"),
                    maxTempC: json.daily.temperature_2m_max[i],
                    minTempC: json.daily.temperature_2m_min[i],
                    weatherCode: json.daily.weather_code[i],
                    icon: Icons.getWeatherIcon(json.daily.weather_code[i])
                });
            forecast = forecastList;

            const hourlyList = [];
            const now = new Date();
            for (let i = 0; i < json.hourly.time.length; i++) {
                const time = new Date(json.hourly.time[i].replace("T", " "));

                if (time < now)
                    continue;

                hourlyList.push({
                    timestamp: json.hourly.time[i],
                    hour: time.getHours(),
                    tempC: Math.round(json.hourly.temperature_2m[i]),
                    precipChance: json.hourly.precipitation_probability[i],
                    weatherCode: json.hourly.weather_code[i],
                    icon: Icons.getWeatherIcon(json.hourly.weather_code[i])
                });
            }
            hourlyForecast = hourlyList;
        });
    }

    function getWeatherUrl(): string {
        if (!loc || loc.indexOf(",") === -1)
            return "";

        const [lat, lon] = loc.split(",").map(s => s.trim());
        const baseUrl = "https://api.open-meteo.com/v1/forecast";
        const params = ["latitude=" + lat, "longitude=" + lon, "hourly=weather_code,temperature_2m,precipitation_probability", "daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset", "current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m", "timezone=auto", "forecast_days=7"];

        return baseUrl + "?" + params.join("&");
    }

    function getWeatherCondition(code: string): string {
        const conditions = {
            "0": Tr.tr("Clear"),
            "1": Tr.tr("Clear"),
            "2": Tr.tr("Partly cloudy"),
            "3": Tr.tr("Overcast"),
            "45": Tr.tr("Fog"),
            "48": Tr.tr("Fog"),
            "51": Tr.tr("Drizzle"),
            "53": Tr.tr("Drizzle"),
            "55": Tr.tr("Drizzle"),
            "56": Tr.tr("Freezing drizzle"),
            "57": Tr.tr("Freezing drizzle"),
            "61": Tr.tr("Light rain"),
            "63": Tr.tr("Rain"),
            "65": Tr.tr("Heavy rain"),
            "66": Tr.tr("Light rain"),
            "67": Tr.tr("Heavy rain"),
            "71": Tr.tr("Light snow"),
            "73": Tr.tr("Snow"),
            "75": Tr.tr("Heavy snow"),
            "77": Tr.tr("Snow"),
            "80": Tr.tr("Light rain"),
            "81": Tr.tr("Rain"),
            "82": Tr.tr("Heavy rain"),
            "85": Tr.tr("Light snow showers"),
            "86": Tr.tr("Heavy snow showers"),
            "95": Tr.tr("Thunderstorm"),
            "96": Tr.tr("Thunderstorm with hail"),
            "99": Tr.tr("Thunderstorm with hail")
        };
        return conditions[code] || Tr.trCtx("Unknown", "weather condition");
    }

    onLocChanged: fetchWeatherData()
    onCitiesLoadedChanged: {
        if (!citiesLoaded || !pendingCoords)
            return;

        const coords = pendingCoords;
        pendingCoords = "";
        fetchCityFromCoords(coords);
    }

    Connections {
        function onWeatherLocationChanged(): void {
            root.reload(true);
        }

        target: GlobalConfig.services
    }

    Connections {
        function onActiveConnectionChanged(): void {
            const conn = Nmcli.activeConnection;
            if (!conn)
                return;

            const prev = root.lastActiveConnection;
            root.lastActiveConnection = conn;

            if (GlobalConfig.services.weatherLocation)
                return;

            if ((prev && prev !== conn) || !root.loc)
                networkChangeTimer.restart();
        }

        target: Nmcli
    }

    Timer {
        interval: 3600000 // 1 hour
        running: true
        repeat: true
        onTriggered: {
            if (!GlobalConfig.services.weatherLocation)
                root.reload();
            else
                root.fetchWeatherData();
        }
    }

    Timer {
        id: networkChangeTimer

        interval: 5000
        repeat: false
        onTriggered: root.reload(true)
    }

    Timer {
        id: beaconTimeoutTimer

        interval: 8000
        repeat: false
        onTriggered: {
            if (root.beaconTimeoutCallback)
                root.beaconTimeoutCallback();
        }
    }

    Process {
        id: wifiScanProc

        command: ["nmcli", "-t", "-f", "BSSID,SIGNAL,CHAN,SSID", "device", "wifi", "list"]

        stdout: StdioCollector {
            id: wifiScanOut
        }

        onExited: code => {
            Qt.callLater(() => {
                if (root.wifiScanHandled)
                    return;
                root.wifiScanHandled = true;

                if (GlobalConfig.services.weatherLocation) {
                    root.locationRequestPending = false;
                    return;
                }

                if (code !== 0) {
                    console.info(lc, `nmcli wifi scan exited with code ${code}, falling back to IP lookup`);
                    root.locateViaIp();
                    return;
                }

                const aps = root.parseWifiAps(wifiScanOut.text ?? "");
                if (aps.length < 2) {
                    console.info(lc, `Only ${aps.length} Wi-Fi AP(s) available, falling back to IP lookup`);
                    root.locateViaIp();
                    return;
                }

                root.queryBeaconDb(aps);
            });
        }

        onRunningChanged: {
            if (!running && !root.wifiScanHandled) {
                Qt.callLater(() => {
                    if (!wifiScanProc.running && !root.wifiScanHandled) {
                        root.wifiScanHandled = true;
                        root.locateViaIp();
                    }
                });
            }
        }
    }

    Timer {
        id: ipApiRetryTimer

        repeat: false

        onTriggered: {
            const remaining = root.ipApiBlockedUntil - Date.now();

            if (remaining > 0) {
                interval = Math.ceil(remaining);
                restart();
            } else {
                root.reload();
            }
        }
    }

    Timer {
        id: citiesSaveTimer

        interval: 1000
        onTriggered: {
            if (!root.citiesLoaded)
                return;

            const data = {};
            root.cachedCities.forEach((cityName, coords) => data[coords] = cityName);
            citiesStorage.setText(JSON.stringify(data));
        }
    }

    ElapsedTimer {
        id: timer
    }

    FileView {
        id: citiesStorage

        printErrors: false
        path: `${Paths.cache}/cities.json`
        onLoaded: {
            try {
                const data = JSON.parse(text());
                for (const [coords, cityName] of Object.entries(data))
                    if (!root.cachedCities.has(coords))
                        root.cachedCities.set(coords, cityName);
            } catch (error) {
                console.warn(lc, `Unable to parse cached cities: ${error}`);
            }

            root.citiesLoaded = true;
        }
        onLoadFailed: err => {
            root.citiesLoaded = true;
            if (err === FileViewError.FileNotFound)
                Qt.callLater(() => setText("{}"));
            else
                console.warn(lc, `Unable to load cached cities: ${err}`);
        }
    }

    LoggingCategory {
        id: lc

        name: "caelestia.qml.services.weather"
        defaultLogLevel: LoggingCategory.Info
    }
}
