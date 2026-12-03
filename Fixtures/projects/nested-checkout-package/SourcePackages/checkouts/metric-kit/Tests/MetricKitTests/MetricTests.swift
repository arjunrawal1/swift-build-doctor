import MetricKit
import MetricTestSupport

func testRecord() {
    TestHelper.expect { Metric.record("test") }
}
