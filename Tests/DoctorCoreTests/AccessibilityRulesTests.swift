import Foundation
import Testing
@testable import DoctorCore

@Suite struct AccessibilityRulesTests {
    private func runRule(_ rule: any SourceRule, on source: String) -> [Finding] {
        SourceAnalyzer.analyzeSnippet(source, rules: [rule]).findings
    }

    // 38. accessibility/icon-button-missing-label
    @Test func iconButtonMissingLabelPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct ActionBar: View {
            var body: some View {
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark")
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct ActionBar: View {
            var body: some View {
                VStack {
                    Button { close() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                    Button { save() } label: { Label("Save", systemImage: "checkmark") }
                    Button("Cancel") { cancel() }
                }
            }
        }
        """
        #expect(runRule(IconButtonMissingLabelRule(), on: bad).count == 1)
        #expect(runRule(IconButtonMissingLabelRule(), on: good).isEmpty)
    }

    // 39. accessibility/image-missing-accessibility
    @Test func imageMissingAccessibilityPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct HeroCard: View {
            var body: some View {
                VStack {
                    Image("hero-banner")
                        .resizable()
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct HeroCard: View {
            var body: some View {
                VStack {
                    Image("hero-banner").accessibilityLabel("Featured banner")
                    Image("divider").accessibilityHidden(true)
                    Image(decorative: "bg-pattern")
                    Button { } label: { Image(systemName: "star") }
                }
            }
        }
        """
        #expect(runRule(ImageMissingAccessibilityRule(), on: bad).count == 1)
        #expect(runRule(ImageMissingAccessibilityRule(), on: good).isEmpty)
    }

    // 40. accessibility/tap-gesture-instead-of-button
    @Test func tapGestureInsteadOfButtonPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct RowView: View {
            var body: some View {
                HStack {
                    Text("Open")
                }
                .onTapGesture { open() }
            }
        }
        """
        let good = """
        import SwiftUI
        struct RowView: View {
            var body: some View {
                VStack {
                    Button(action: open) { Text("Open") }
                    HStack { Text("Open") }
                        .onTapGesture { open() }
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
        """
        #expect(runRule(TapGestureInsteadOfButtonRule(), on: bad).count == 1)
        #expect(runRule(TapGestureInsteadOfButtonRule(), on: good).isEmpty)
    }

    // 41. accessibility/fixed-font-size
    @Test func fixedFontSizePositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct TitleView: View {
            var body: some View {
                VStack {
                    Text("Hello").font(.system(size: 18, weight: .bold))
                    Text("Custom").font(Font.custom("Avenir", fixedSize: 16))
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct TitleView: View {
            @ScaledMetric private var titleSize: CGFloat = 18
            var body: some View {
                VStack {
                    Text("Hello").font(.headline)
                    Text("Scaled").font(.system(size: titleSize))
                    Text("Custom").font(Font.custom("Avenir", size: 16, relativeTo: .body))
                }
            }
        }
        """
        #expect(runRule(FixedFontSizeRule(), on: bad).count == 2)
        #expect(runRule(FixedFontSizeRule(), on: good).isEmpty)
    }

    // 42. accessibility/hidden-interactive-control
    @Test func hiddenInteractiveControlPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct FormView: View {
            var body: some View {
                VStack {
                    Button("Submit") { submit() }
                        .accessibilityHidden(true)
                    HStack {
                        Toggle("Alerts", isOn: .constant(true))
                    }
                    .accessibilityHidden(true)
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct FormView: View {
            var body: some View {
                HStack {
                    Image(systemName: "bell").accessibilityHidden(true)
                    Button("Submit") { submit() }
                }
            }
        }
        """
        #expect(runRule(HiddenInteractiveControlRule(), on: bad).count == 2)
        #expect(runRule(HiddenInteractiveControlRule(), on: good).isEmpty)
    }

    @Test func hiddenInteractiveControlModalScrimExemption() {
        let scrims = """
        import SwiftUI
        struct ModalOverlay: View {
            let dismiss: () -> Void
            var body: some View {
                ZStack {
                    Color.black
                        .opacity(0.4)
                        .ignoresSafeArea()
                        .onTapGesture { dismiss() }
                        .accessibilityHidden(true)

                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .ignoresSafeArea()
                        .onTapGesture { dismiss() }
                        .accessibilityHidden(true)

                    backdropScrim
                        .opacity(0.5)
                        .onTapGesture { dismiss() }
                        .accessibilityHidden(true)
                }
            }
            var backdropScrim: some View { Color.black }
        }
        """
        #expect(runRule(HiddenInteractiveControlRule(), on: scrims).isEmpty)

        let nonScrimHiddenControls = """
        import SwiftUI
        struct BrokenControls: View {
            @State private var text = ""
            @State private var value = 0.5
            var body: some View {
                VStack {
                    Link("Help", destination: URL(string: "https://example.com")!)
                        .accessibilityHidden(true)
                    TextField("Email", text: $text)
                        .accessibilityHidden(true)
                    Slider(value: $value)
                        .accessibilityHidden(true)
                    Text("Close")
                        .onTapGesture { }
                        .accessibilityHidden(true)
                    HStack {
                        Image(systemName: "xmark")
                        Text("Dismiss")
                    }
                    .onTapGesture { }
                    .accessibilityHidden(true)
                }
            }
        }
        """
        let findings = runRule(HiddenInteractiveControlRule(), on: nonScrimHiddenControls)
        #expect(findings.count == 5)
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    // 43. accessibility/unreduced-repeating-motion
    @Test func unreducedRepeatingMotionPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct PulseDot: View {
            @State private var pulse = false
            var body: some View {
                Circle()
                    .scaleEffect(pulse ? 1.2 : 1.0)
                    .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: pulse)
            }
        }
        """
        let good = """
        import SwiftUI
        struct PulseDot: View {
            @Environment(\\.accessibilityReduceMotion) private var reduceMotion
            @State private var pulse = false
            var body: some View {
                Circle()
                    .scaleEffect(pulse ? 1.2 : 1.0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1).repeatForever(autoreverses: true), value: pulse)
            }
        }
        """
        #expect(runRule(UnreducedRepeatingMotionRule(), on: bad).count == 1)
        #expect(runRule(UnreducedRepeatingMotionRule(), on: good).isEmpty)
    }
}
