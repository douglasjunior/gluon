import SwiftUI

enum StatusKind {
    case ok, wait, running, warn, error
}

struct StatusIcon: View {
    var kind: StatusKind
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Group {
            switch kind {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.green)
            case .wait: Image(systemName: "circle").foregroundColor(Theme.text3)
            case .warn: Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Theme.warn)
            case .error: Image(systemName: "xmark.octagon.fill").foregroundColor(Theme.danger)
            case .running:
                if reduce {
                    Image(systemName: "ellipsis.circle").foregroundColor(Theme.text2)
                } else {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                }
            }
        }
        .font(.system(size: 18)).frame(width: 22, height: 22)
    }
}

/// A status row shared by the check list and the progress list.
struct TaskRowView: View {
    var kind: StatusKind
    var title: String
    var detail: String
    var trailing: String?
    var action: (() -> Void)?
    var actionTitle: LocalizedStringKey?
    var busy = false

    var body: some View {
        HStack(spacing: 12) {
            StatusIcon(kind: kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 13)).foregroundColor(kind == .error ? Theme.danger : Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let action, let actionTitle {
                if busy { ProgressView().controlSize(.small) }
                Button(actionTitle, action: action).buttonStyle(FilledButton(height: 28)).disabled(busy)
            }
            if let trailing { Text(trailing).font(.system(size: 13).monospacedDigit()).foregroundColor(Theme.text2) }
        }
        .padding(.vertical, 10).padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

/// A card that holds a list of rows separated by dividers (the rows run edge to edge inside the card padding).
struct RowListCard<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let items: Data
    @ViewBuilder let row: (Data.Element) -> Row

    var body: some View {
        Card {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().overlay(Theme.borderSubtle) }
                    row(item)
                }
            }.padding(-16).padding(.vertical, 4)
        }
    }
}
