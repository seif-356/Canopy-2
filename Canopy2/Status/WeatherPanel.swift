import SwiftUI

/// The notch's weather page: place, temperature, high/low and humidity, and the
/// next hours.
struct WeatherPanel: View {
    @ObservedObject var weather: WeatherService

    var body: some View {
        if let now = weather.current {
            VStack(spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(now.place.isEmpty ? "Weather" : now.place)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(now.rounded)
                            .font(.system(size: 38, weight: .light).monospacedDigit())
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 4) {
                        Image(systemName: now.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 26))
                        if let high = now.high, let low = now.low {
                            Text("H:\(Int(high.rounded()))°  L:\(Int(low.rounded()))°")
                        }
                        if let humidity = now.humidity {
                            Label("\(humidity)%", systemImage: "humidity.fill")
                        }
                    }
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.75))
                }
                if !now.hourly.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(Array(now.hourly.prefix(6).enumerated()), id: \.element.id) { index, hour in
                            VStack(spacing: 5) {
                                Text(index == 0 ? "Now" : hour.time.formatted(.dateTime.hour()))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                                Image(systemName: hour.symbol)
                                    .symbolRenderingMode(.multicolor)
                                    .font(.system(size: 14))
                                    .frame(height: 16)
                                Text(hour.rounded)
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
                }
            }
            .padding(.top, 2)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "cloud.sun")
                    .font(.system(size: 22))
                Text(weather.status)
                    .font(.system(size: 12))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(Color.white.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
