import Foundation

@MainActor
enum ControlService {
    static func response(for request: ControlRequest, model: AppModel) async -> ControlResponse {
        switch request.command {
        case .list:
            let profiles = model.profiles.map { ControlProfile(id: $0.id, name: $0.name) }
            return ControlResponse(
                ok: true,
                message: "\(profiles.count) profile\(profiles.count == 1 ? "" : "s").",
                profiles: profiles
            )

        case .activate:
            switch resolve(request, in: model.profiles) {
            case let .failure(message):
                return ControlResponse(ok: false, message: message)
            case let .success(profile):
                guard let report = await model.activateAndWait(profile) else {
                    return ControlResponse(ok: false, message: "An activation is already running.")
                }
                return ControlResponse(ok: report.succeeded, message: report.userMessage())
            }
        }
    }

    private enum Resolution {
        case success(Profile)
        case failure(String)
    }

    private static func resolve(_ request: ControlRequest, in profiles: [Profile]) -> Resolution {
        if let id = request.id {
            guard let profile = profiles.first(where: { $0.id == id }) else {
                return .failure("No profile has that identifier.")
            }
            return .success(profile)
        }

        guard let name = request.profile, !name.isEmpty else {
            return .failure("Specify a profile name or identifier.")
        }

        let matches = profiles.filter { $0.name == name }
        switch matches.count {
        case 0:
            return .failure("No profile named “\(name)”.")
        case 1:
            return .success(matches[0])
        default:
            return .failure("More than one profile is named “\(name)”. Use --id instead.")
        }
    }
}
