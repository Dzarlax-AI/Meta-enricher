import CoreGraphics
import Foundation
import FoundationModels

/// The model that is part of Apple Intelligence. It runs on this Mac and reads photos since macOS 27.
nonisolated enum AppleModelService {
    enum Status: Equatable, Sendable {
        case ready
        case turnedOff
        case downloading
        /// Older macOS, or a Mac without Apple Intelligence.
        case unsupported
    }

    static var status: Status {
        guard #available(macOS 27.0, *) else { return .unsupported }
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available: return model.capabilities.contains(.vision) ? .ready : .unsupported
        case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
        case .unavailable(.modelNotReady): return .downloading
        case .unavailable: return .unsupported
        }
    }

    static func enrichPhoto(
        imageURL: URL, sessionNotes: String, existingMeta: PhotoMeta, fields: Set<EnrichField>
    ) async throws -> PhotoMeta {
        guard #available(macOS 27.0, *), status == .ready else { throw AppleModelError.notReady }
        let image = try PhotoPrompt.image(at: imageURL)
        let prompt = "Describe this photo."
            + PhotoPrompt.context(sessionNotes: sessionNotes, existingMeta: existingMeta, fields: fields)

        let session = LanguageModelSession(
            instructions: "You write metadata for a photographer's library. Answer in English."
        )
        do {
            let answer = try await session.respond(generating: PhotoDescription.self) {
                prompt
                Attachment(image)
            }.content
            return PhotoPrompt.meta(
                title: answer.title, description: answer.description, keywords: answer.keywords,
                city: answer.city, country: answer.country
            )
        } catch LanguageModelError.guardrailViolation, LanguageModelError.refusal {
            throw AppleModelError.declined
        }
    }
}

@available(macOS 27.0, *)
@Generable
private nonisolated struct PhotoDescription {
    @Guide(description: "Concise, evocative title without camera settings, at most 80 characters")
    var title: String
    @Guide(description: "One to three sentences about the subject, mood and composition")
    var description: String
    @Guide(description: "Tags for subjects, style, mood, colors and genre", .count(5...10))
    var keywords: [String]
    @Guide(description: "City, only if signs or landmarks make it certain, otherwise null")
    var city: String?
    @Guide(description: "Country, only if signs or landmarks make it certain, otherwise null")
    var country: String?
}

nonisolated enum AppleModelError: LocalizedError {
    case notReady
    case declined

    var errorDescription: String? {
        switch self {
        case .notReady: String(localized: "Apple Intelligence isn't ready on this Mac.")
        case .declined: String(localized: "Apple's model declined to describe this photo. You can switch to Ollama in Settings.")
        }
    }
}
