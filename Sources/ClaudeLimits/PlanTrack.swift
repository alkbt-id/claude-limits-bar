import SwiftUI

/// Шкала тарифов с подписями и необязательной точкой расхода.
struct PlanTrack: View {
    struct Item {
        /// Название тарифа и цена для подписи под сегментом.
        let label: String
        /// Выделить текущий тариф синей рамкой и плашкой «Сейчас».
        let current: Bool
    }

    /// Сегменты шкалы в порядке слева направо.
    let items: [Item]
    /// Доля ширины шкалы от 0 до 1. Значение nil скрывает точку.
    let position: Double?
    /// Подсказка при наведении на точку.
    let hint: String

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    HStack(spacing: 3) {
                        ForEach(items.indices, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 4)
                                .fill(LinearGradient(
                                    colors: [0, 0.5, 1].map { Palette.color($0).opacity(0.3) },
                                    startPoint: .leading, endPoint: .trailing))
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .stroke(items[index].current ? Color.blue : .clear, lineWidth: 2))
                        }
                    }
                    .frame(height: 10)
                    if let position {
                        let segment = position * Double(items.count)
                        let color = Palette.color(position >= 1 ? 1 : segment - segment.rounded(.down))
                        Circle().fill(color)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                            .frame(width: 16, height: 16)
                            .offset(x: min(max(position * width - 8, 0), width - 16))
                            .help(hint)
                    }
                }
            }
            .frame(height: 16)
            HStack(spacing: 3) {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    Text("\(item.current ? "Сейчас · " : "")\(item.label)")
                        .font(.caption2.weight(item.current ? .bold : .regular))
                        .foregroundStyle(item.current ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .background(item.current ? Color(red: 0.06, green: 0.27, blue: 0.62) : .clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                }
            }
        }
    }
}
