import SwiftUI

struct Card<Content: View>: View {
    var selected = false
    var fill: Color = T.bgSurface
    @ViewBuilder var content: Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        content
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? T.bgRaised : fill))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? T.blue : (contrast == .increased ? T.text2 : T.borderSubtle),
                        lineWidth: selected || contrast == .increased ? 2 : 1))
    }
}
