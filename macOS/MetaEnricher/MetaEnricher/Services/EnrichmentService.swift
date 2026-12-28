import Foundation

/// Produces metadata suggestions for a photo: location from its GPS coordinates when possible,
/// everything else from the vision model.
enum EnrichmentService {
    typealias Geocode = (_ lat: Double, _ lon: Double) async -> (city: String?, country: String?)
    typealias Generate = (_ context: PhotoMeta, _ fields: Set<EnrichField>) async throws -> PhotoMeta

    static func suggest(
        for url: URL, meta: PhotoMeta, fields: Set<EnrichField>,
        engine: AIEngine, sessionNotes: String
    ) async throws -> PhotoMeta {
        try await suggest(
            meta: meta,
            fields: fields,
            geocode: { await GeocodingService.shared.reverseGeocode(lat: $0, lon: $1) },
            generate: { context, fields in
                switch engine {
                case .apple:
                    try await AppleModelService.enrichPhoto(
                        imageURL: url, sessionNotes: sessionNotes, existingMeta: context, fields: fields
                    )
                case .ollama(let server, let model):
                    try await OllamaService.shared.enrichPhoto(
                        imageURL: url, server: server, model: model,
                        sessionNotes: sessionNotes, existingMeta: context, fields: fields
                    )
                }
            }
        )
    }

    static func suggest(
        meta: PhotoMeta, fields: Set<EnrichField>, geocode: Geocode, generate: Generate
    ) async throws -> PhotoMeta {
        var context = meta
        var remaining = fields
        var gpsLocation: String?

        if fields.contains(.location), let lat = meta.gpsLat, let lon = meta.gpsLon {
            let place = await geocode(lat, lon)
            // A country alone is less than the model may recognise, so it needs a city
            if let city = place.city {
                gpsLocation = [city, place.country].compactMap(\.self).joined(separator: ", ")
                context.location = gpsLocation
                remaining.remove(.location)
            }
        }
        try Task.checkCancellation()

        var result = remaining.isEmpty ? PhotoMeta() : try await generate(context, remaining)
        if let gpsLocation { result.location = gpsLocation }
        return result
    }
}
