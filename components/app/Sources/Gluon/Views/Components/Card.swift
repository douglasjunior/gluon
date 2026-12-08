import SwiftUI

struct Card<Content: View>: View {
    var selected = false
    var fill: Color = Theme.bgSurface
    @ViewBuilder var content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        content
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Theme.bgRaised : fill))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Theme.blue : (contrast == .increased ? Theme.text2 : Theme.borderSubtle),
                        lineWidth: selected || contrast == .increased ? 2 : 1))
    }
}
