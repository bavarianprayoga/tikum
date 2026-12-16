# Reference data and places

Categories, areas and the Google Places proxy behind the location picker. Thesis Tabel 3.4 commits to Places API (Autocomplete, Place Details) and the Geocoding API, and Tabel 3.38 lists the endpoints below. The screens that call them are in [app-structure.md § Location picker](../../frontend/app-structure.md#location-picker).

The Google API key is a server secret (`GOOGLE_MAPS_API_KEY`). The app only holds the Maps SDK key, which is restricted to the app's package name and signing certificate.

## `GET /categories`

```json
{
  "items": [
    { "id": 1, "name": "Sports", "slug": "sports" },
    { "id": 2, "name": "Games", "slug": "games" },
    { "id": 3, "name": "Automotive", "slug": "automotive" },
    { "id": 4, "name": "Food & Drinks", "slug": "food_drinks" },
    { "id": 5, "name": "Entertainment", "slug": "entertainment" },
    { "id": 6, "name": "Creative & Learning", "slug": "creative_learning" },
    { "id": 7, "name": "Others", "slug": "others" }
  ]
}
```

Seeded data ([database.md § Seed data](../database.md#seed-data)). The response is cacheable: `Cache-Control: private, max-age=86400`.

### Category rules

Seven flat categories, without subcategories. Each one has a stable `slug` apart from its display `name`, so a label can change without touching data. Its helper text lists example activities, shown in onboarding and on the category cards in Discover:

| Category | Helper text |
| --- | --- |
| Sports | Badminton, Futsal, Running, Hiking. |
| Games | Video Games, Board Games, Chess. |
| Automotive | Morning ride, Touring, Car Meetups. |
| Food & Drinks | Coffee, Dining, Food Hunting. |
| Entertainment | Concerts, Karaoke, Movies, Parties. |
| Creative & Learning | Photography, Workshops, Study Groups. |
| Others | Anything that doesn't fit above |

- A category says only what people will be doing. Vibe or purpose (casual, competitive, meeting people), location or event (Car Free Day), skill level, indoor or outdoor, and price aren't categories. A specific activity (padel within Sports) is found through search.
- Labels are English nouns ("Running", not "Go Running"). Helper text uses descriptive terms over local ones ("Morning ride", not "Sunmori") and lists examples without "etc.".
- An activity goes where users would look for it first, with these boundaries:

| Case | Rule | Result |
| --- | --- | --- |
| Sports or Automotive | Human-powered → Sports; motorised → Automotive | Cycling, skateboarding, hiking → Sports; Sunmori, car meetups → Automotive |
| Food & Drinks or Entertainment | The main plan is eating or drinking → Food & Drinks; watching, singing or attending a show → Entertainment | Karaoke → Entertainment |
| Sports or Games | Played at a table or on a screen → Games | Chess → Games |
| Grey areas (e-bike) | Gathering for the exercise → Sports; for the vehicle → Automotive | Decided case by case with this rule |

- Others requires an activity (`custom_category`, [Session](objects.md#session)). Activities that keep recurring in Others are candidates for a new category, e.g. a Travel & Trips category, defined by going somewhere, if camping and beach trips grow.

Needs a token but no profile: onboarding shows the interest picker before `POST /me`, so this endpoint never answers `403 PROFILE_REQUIRED`.

**Responses:** `200`. `401 UNAUTHENTICATED`.

## `GET /areas/districts`

Kecamatan list for the Area filter, which matches sessions by kecamatan, and for the Home area picker. Reads table `districts` ([database.md](../database.md#districts)); items are [District](objects.md#district) objects.

| Param | Notes |
| --- | --- |
| `q` | Optional prefix filter on the kecamatan name, case-insensitive (`ilike`). `%` and `_` match themselves, not any characters. |

```json
{
  "items": [
    { "code": "36.74.03", "name": "Pondok Aren", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
    { "code": "31.74.05", "name": "Kebayoran Lama", "city": "Jakarta Selatan", "city_label": "South Jakarta" }
  ]
}
```

`code` is the Kemendagri kecamatan code, the primary key of `districts` and the value of `areas.district_code` (the first three segments of `areas.code`). Names alone aren't unique across cities, so search filters by `district_code`. Items are ordered by name, then city. The list is short (one row per kecamatan), so it isn't paginated.

Needs a token but no profile: `POST /me` takes `home_district_code`, so onboarding may list the districts before the profile exists, and this endpoint never answers `403 PROFILE_REQUIRED`.

**Responses:** `200`. `400 VALIDATION_FAILED` (empty `q`, unknown parameter). `401 UNAUTHENTICATED`.

## `GET /areas/nearby`

The areas nearest a point, ordered by distance to their centre. Used by "Change area" in the location picker. The host may only pick one of these 6, never an area searched country-wide, so a venue can't be saved in an area far from its pin ([sessions.md § The area rule](sessions.md#validation-for-status-open-uc-04-alternate-flow-2a)).

| Param | Notes |
| --- | --- |
| `lat`, `lng` | Required. Decimal degrees, `lat` in [-90, 90], `lng` in [-180, 180]. An empty value fails validation; it isn't read as 0. |
| `limit` | 1–6, default 6. |

```json
{
  "items": [
    { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang", "distance_km": 0.6 }
  ]
}
```

Query: `order by center <-> st_point(lng, lat)::geography limit 6` with the GiST index on `areas.center` ([PostGIS KNN `<->`](https://postgis.net/docs/geometry_distance_knn.html)). `distance_km` is `ST_Distance` (geography, on the spheroid) rounded to one decimal ([conventions.md § Money and numbers](conventions.md#money-and-numbers)).

**Errors:** `400 VALIDATION_FAILED`, `403 PROFILE_REQUIRED`.

## `GET /places/autocomplete`

Suggestions while the host types (screen 6f).

| Param | Notes |
| --- | --- |
| `q` | Required, ≥ 3 characters. The app sends it after a short pause, not on every keystroke. |
| `session_token` | Required UUID (Google accepts at most 36 URL-safe characters; a v4 UUID is its recommendation). The app generates one per search and reuses it for the `GET /places/{place_id}` call that ends the search, so Google bills the search as one session ([session tokens](https://developers.google.com/maps/documentation/places/web-service/place-session-tokens)). |
| `lat`, `lng` | Optional bias point (the current location), both or neither. Without them the API uses the centre of the caller's home district; without a home district, no bias. |

Upstream: Autocomplete (New), `POST https://places.googleapis.com/v1/places:autocomplete` with `input`, `sessionToken`, `includedRegionCodes: ["id"]`, `languageCode: "id"` and, when there is a bias point, a 30 km `locationBias.circle` ([Autocomplete (New)](https://developers.google.com/maps/documentation/places/web-service/place-autocomplete)). Items map `suggestions[].placePrediction`: `placeId`, `structuredFormat.mainText.text` and `structuredFormat.secondaryText.text` (`""` when Google sends none, as for "Indonesia"). Google omits `suggestions` when nothing matches, and the API answers `items: []`.

```json
{
  "items": [
    { "place_id": "ChIJ…", "primary_text": "GOR Bintaro", "secondary_text": "Jl. Bintaro Utama 3A, Pondok Aren, Tangerang Selatan" }
  ],
  "attribution": "powered_by_google"
}
```

The app shows "powered by Google" under the results, and the Google logo on maps ([Places API policies](https://developers.google.com/maps/documentation/places/web-service/policies)).

**Errors:** `400 VALIDATION_FAILED` (`q` under 3 characters, `session_token` not a UUID, only one of `lat`/`lng`, a coordinate out of range), `403 PROFILE_REQUIRED`, `429 TOO_MANY_REQUESTS` ([limits](#google-usage-and-cost)), `502 UPSTREAM_UNAVAILABLE`.

## `GET /places/{place_id}`

Details for a picked suggestion, plus the area match.

| Param | Notes |
| --- | --- |
| `place_id` (path) | Google place id. Accepted characters: `A–Z a–z 0–9 _ -`, at most 512, so the value can't change the upstream URL path; anything else is `400 VALIDATION_FAILED`. |
| `session_token` | Optional UUID: the token from the autocomplete calls, which ends the session. Omitted when re-fetching a stored `place_id` outside a search. |

Upstream: Place Details (New), `GET https://places.googleapis.com/v1/places/{place_id}?languageCode=id[&sessionToken=…]` with `X-Goog-FieldMask: id,displayName,formattedAddress,shortFormattedAddress,addressComponents,location,googleMapsUri` ([Place Details (New)](https://developers.google.com/maps/documentation/places/web-service/place-details)). Never `*`, which bills the most expensive tier. `languageCode=id` because area matching compares Indonesian names. `shortFormattedAddress` is requested but not returned yet.

```json
{
  "place_id": "ChIJ…",
  "name": "GOR Bintaro",
  "address": "Jl. Bintaro Utama 3A, Pondok Karya, Kec. Pondok Aren, Kota Tangerang Selatan, Banten 15225",
  "location": { "lat": -6.2722, "lng": 106.7183 },
  "google_maps_uri": "https://maps.google.com/?cid=…",
  "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
  "nearby_areas": [
    { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang", "distance_km": 0.6 }
  ]
}
```

**Area matching**, implemented in `AreaMatcher`. Which areas the kelurahan is matched against depends on the endpoint:

| Endpoint | Candidates | Rule | Why |
| --- | --- | --- | --- |
| `GET /places/{place_id}` | The areas of the city named by level 2 | Steps 1–5 | Google's level 2 carries the city type (`Kota`, `Kabupaten`). |
| [`GET /places/reverse-geocode`](#get-placesreverse-geocode) | `nearby_areas`, the 6 areas nearest the pin | Steps 1, 2, 4, 5 (step 3 skipped) | For a dropped pin the host can only save one of those 6 (`AREA_NOT_NEAR_PIN`, [sessions.md § Validation](sessions.md#validation-for-status-open-uc-04-alternate-flow-2a)). |

1. Read levels 2 (city or regency), 3 (kecamatan) and 4 (kelurahan). From Google: `addressComponents` whose `types` contains `administrative_area_level_N` (a component can come without `types`, like "18, Blok" at GOR Pinguin Bintaro); the name is `longText`, or `long_name` from Geocoding. Ignore RT, RW and street numbers.
2. Normalise names: lowercase; strip a leading `Kecamatan`, `Kec.`, `Kota Administrasi`, `Kota Adm.`, `Kota`, `Kabupaten Administrasi`, `Kab. Adm.`, `Kabupaten`, `Kab.`; strip spaces and punctuation. `Kota Administrasi` is the unabbreviated `Kota Adm.` (Kemendagri's spelling for the Jakarta cities), and `Kabupaten Administrasi` the one for Kepulauan Seribu, which Google returns in full.
3. Match the city by name and type (`kota` or `kabupaten`, `districts.city_type`). Without the type, Kota Tangerang and Kabupaten Tangerang look the same. The type comes from the level-2 prefix (`Kota`, `Kota Adm.`, `Kota Administrasi` → `kota`; `Kabupaten`, `Kab.`, `Kabupaten Administrasi`, `Kab. Adm.` → `kabupaten`); a level-2 name without one of these prefixes can't be typed and matches nothing.
4. Match the kelurahan within that city (or among `nearby_areas` for a dropped pin). If two share a name, use the kecamatan to choose; if the kecamatan doesn't single one out, there is no match.
5. No match, or no level 4: `area` is `null` and the host must pick one of `nearby_areas` before saving.

A place's `area` can lie outside `nearby_areas`. The host can still save it: `POST` and `PATCH /sessions` repeat steps 1–5 from a Place Details call with `addressComponents,location` only (Place Details Essentials, where this endpoint's mask bills as Place Details Pro, or Enterprise + Atmosphere when it ends a search; [Google usage and cost](#google-usage-and-cost)), while the pin stays within 10 m of the place ([sessions.md § Validation](sessions.md#validation-for-status-open-uc-04-alternate-flow-2a)).

Data access: the API lists the distinct (`city`, `city_type`) pairs of `districts`, picks the city in TypeScript, then loads that city's areas (`areas.city` joined to `districts.city_type`, served by the btree on `areas (city, name)`) and matches them in TypeScript. The normalisation exists once, in `AreaMatcher`, not again in SQL. `nearby_areas` are always the 6 areas nearest `location`, the same query as [`GET /areas/nearby`](#get-areasnearby).

`name` and `address` pre-fill editable fields. Google content other than `place_id` isn't cached server-side: the [Places API policies](https://developers.google.com/maps/documentation/places/web-service/policies) allow storing `place_id` indefinitely and coordinates for up to 30 days, and other content not at all. Sessions store what the host confirmed. Tikum runs for testing only; a real launch would have to check how host-edited names and addresses count, and re-fetch details by `place_id` where needed.

**Errors:** `400 VALIDATION_FAILED`, `403 PROFILE_REQUIRED`, `404 NOT_FOUND` (Google answers HTTP 404 `NOT_FOUND` for an obsolete place id, [Place IDs](https://developers.google.com/maps/documentation/places/web-service/place-id), and HTTP 400 `INVALID_ARGUMENT` "The provided Place ID: … is not valid" for an id it never issued, observed 29 Nov 2026), `429 TOO_MANY_REQUESTS` ([limits](#google-usage-and-cost)), `502 UPSTREAM_UNAVAILABLE` (timeout, network error, any other non-2xx answer, including any other 400 such as an invalid key, whose body carries the `google.rpc.ErrorInfo` reason `API_KEY_INVALID`).

## `GET /places/reverse-geocode`

Address and area for a dragged pin (screen 6e). The app calls it once the pin stops moving.

| Param | Notes |
| --- | --- |
| `lat`, `lng` | Required, as in [`GET /areas/nearby`](#get-areasnearby). |

Upstream: the Geocoding API (`ReverseGeocoder` port), `GET https://maps.googleapis.com/maps/api/geocode/json?latlng={lat},{lng}&language=id&key=…` ([reverse geocoding](https://developers.google.com/maps/documentation/geocoding/requests-reverse-geocoding)). `language=id` because area matching compares Indonesian names.

| | From the Geocoding answer |
| --- | --- |
| `address` | `results[0].formatted_address` |
| Level 2 (city) | `administrative_area_level_2` |
| Level 3 (kecamatan) | `administrative_area_level_3` |
| Level 4 (kelurahan) | `administrative_area_level_4` |
| No address | Status `ZERO_RESULTS` |
| Failure (`502`) | A non-2xx answer, or a status other than `OK` and `ZERO_RESULTS`: `OVER_QUERY_LIMIT`, `REQUEST_DENIED`, `INVALID_REQUEST`, `UNKNOWN_ERROR` |
| Logged on failure | HTTP status and body, or `status` and `error_message` |

The key travels in the query string, so the API never logs request URLs. The request runs under the 3 s timeout of [Google usage and cost](#google-usage-and-cost), body read included; a timeout or network error is `502`.

```json
{
  "address": "Jl. Bintaro Utama 3A, Pondok Karya, Kec. Pondok Aren, Kota Tangerang Selatan, Banten 15225",
  "area": { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang" },
  "nearby_areas": [
    { "id": 1520, "name": "Pondok Karya", "district": "Pondok Aren", "district_code": "36.74.03", "city": "Tangerang Selatan", "city_label": "South Tangerang", "distance_km": 0.6 }
  ]
}
```

`nearby_areas` are always the 6 areas nearest the pin (shortened above), and `area` is one of them or `null` ([Area matching](#get-placesplace_id)). A dropped pin has no `place_id`. The host types the venue name.

No address at the point (e.g. a pin at sea) isn't an upstream failure: the answer is `200` with `"address": null`, `"area": null` and the `nearby_areas`.

**Errors:** `400 VALIDATION_FAILED`, `403 PROFILE_REQUIRED`, `429 TOO_MANY_REQUESTS` ([limits](#google-usage-and-cost)), `502 UPSTREAM_UNAVAILABLE` (timeout, network error, or a failure answer from the geocoder, table above).

## Google usage and cost

| Step | API | Billing tier | Free per month |
| --- | --- | --- | --- |
| Typing a search that ends in a pick | Autocomplete (New) | Autocomplete Session Usage | Unlimited |
| Typing a search that is abandoned | Autocomplete (New) | Autocomplete Requests | 10,000 |
| Picking a suggestion (`GET /places/{place_id}` with `session_token`) | Place Details (New) | Place Details Enterprise + Atmosphere | 1,000 |
| Re-fetching a stored `place_id` (no `session_token`) | Place Details (New) | Place Details Pro (`displayName`, `googleMapsUri`) | 5,000 |
| Saving a session with a `place_id` (`POST`, `PATCH /sessions`) | Place Details (New) | Place Details Essentials (`addressComponents,location`) | 10,000 |
| Dragging the pin | Geocoding (reverse) | Geocoding | 10,000 |

A search that ends in a Place Details call with fields above Essentials makes its autocomplete requests free and bills that call at Place Details Enterprise + Atmosphere, "regardless of the fields requested"; a search without a closing call bills each autocomplete request at Autocomplete Requests ([session pricing](https://developers.google.com/maps/documentation/places/web-service/session-pricing)). The free amounts apply per billing tier, summed over the billing account's projects, and reset monthly; usage past them is charged ([pricing](https://developers.google.com/maps/billing-and-pricing/pricing), checked 3 Dec 2026). Google requires a billing account even when usage stays inside them. Check [Google Maps Platform pricing](https://developers.google.com/maps/billing-and-pricing/pricing) before launch.

To keep one account or a looping client from using up the free amounts, the three Places endpoints are rate-limited per user, each with its own count: `GET /places/autocomplete` 60 requests a minute, `GET /places/{place_id}` 20 and `GET /places/reverse-geocode` 30 ([`@nestjs/throttler`](https://docs.nestjs.com/security/rate-limiting), in memory per API process); more answer `429 TOO_MANY_REQUESTS`. The app debounces autocomplete by 300 ms, reverse-geocodes a dragged pin once it stops and fetches details once per pick, so a person stays under them.

The API sets a 3 s timeout on each upstream call (`AbortSignal.timeout`), and doesn't retry.

On a failure the API logs the upstream HTTP status and the first 500 characters of the response body as text, on one line: Places API (New) answers with a `google.rpc.Status` body, `{"error": {"code", "message", "status"}}` ([AIP-193](https://google.aip.dev/193)), and Google's front end with an HTML page on some 5xx. For Geocoding, which answers HTTP 200 with an error `status`, it logs `status` and `error_message`. The response body is read under the same 3 s timeout as the request. It never logs the key or a request URL.
