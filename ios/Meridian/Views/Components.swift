import SwiftUI
import CoreLocation

/// Compact status pill used across screens.
struct StatusPill: View {
    let status: BackendStatus
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.thinMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
    }
    private var color: Color {
        switch status.phase {
        case .ready: .green
        case .connecting: .orange
        case .disconnected: .gray
        case .error: .red
        }
    }
    private var text: String {
        switch status.phase {
        case .ready: status.deviceName ?? "Connected"
        case .connecting: "Connecting…"
        case .disconnected: "Not connected"
        case .error: "Error"
        }
    }
}

struct VerificationBadge: View {
    let verification: LocationController.Verification
    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(color)
    }
    private var title: String {
        switch verification {
        case .idle: "Not verified"
        case .waiting: "Checking CoreLocation…"
        case .confirmed(let d): String(format: "iOS reports this location (Δ %.0f m)", d)
        case .mismatch(let d): d >= 0 ? String(format: "iOS reports a different location (Δ %@)", Geo.humanDistance(d)) : "No location fix from iOS"
        case .noLocationAccess: "Allow location access to verify"
        }
    }
    private var icon: String {
        switch verification {
        case .idle: "questionmark.circle"
        case .waiting: "hourglass"
        case .confirmed: "checkmark.seal.fill"
        case .mismatch: "exclamationmark.triangle.fill"
        case .noLocationAccess: "location.slash"
        }
    }
    private var color: Color {
        switch verification {
        case .confirmed: .green
        case .mismatch, .noLocationAccess: .orange
        default: .secondary
        }
    }
}

struct CoordinateText: View {
    let coordinate: CLLocationCoordinate2D
    var body: some View {
        Text(coordinate.formatted)
            .font(.system(.footnote, design: .monospaced))
            .textSelection(.enabled)
    }
}

struct Card<Content: View>: View {
    let title: String
    var systemImage: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let systemImage { Label(title, systemImage: systemImage).font(.headline) }
            else { Text(title).font(.headline) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}
