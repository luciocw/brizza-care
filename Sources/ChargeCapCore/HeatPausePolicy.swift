import Foundation

/// Pausa a carga com a bateria quente e retoma quando ela esfria.
public enum HeatPausePolicy {
    public static let pauseAt = AlertEvaluator.hotTemperature
    /// Só retoma abaixo disso, para não ficar ligando e desligando.
    public static let resumeBelow = AlertEvaluator.temperatureRearm
    /// Com menos carga que isso, carrega mesmo quente: ficar sem bateria é pior.
    public static let minimumPercent = 20
    /// Teto usado na pausa. Fica igual ou abaixo da carga atual, então a bateria não carrega.
    public static let pausedCeiling = minimumPercent

    public static func shouldPause(battery: BatterySnapshot, isPaused: Bool) -> Bool {
        guard battery.isPluggedIn, battery.percent >= minimumPercent, let celsius = battery.temperatureCelsius else {
            return false
        }
        return celsius >= pauseAt || (isPaused && celsius >= resumeBelow)
    }
}
