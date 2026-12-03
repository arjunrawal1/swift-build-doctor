import MetricSupport

public enum Metric {
    public static func record(_ name: String) {
        Support.write(name)
    }
}
