//
//  AboutView.swift
//  Lighthouse
//
//  Created by Michael Fluharty on 4/16/26.
//

import SwiftUI

/// Open-source credit — and it is an OBLIGATION, not a courtesy.
///
/// Lighthouse tells apart who said what in a recording using **FluidAudio**, which is
/// licensed **Apache 2.0**. Section 4(a) requires giving recipients a copy of the
/// licence and 4(b)–(c) require keeping the attribution notices. The app has shipped
/// that code since 2026-08-20 with nothing on screen naming it; this closes that.
///
/// Michael asked for exactly this — *"credit where we got that feature from in the
/// about sheet"* — after seeing the PLAUD recorder on Amazon: a credit-card-sized
/// device selling for $150–200 **plus a subscription** to do what his app already
/// does on the device for nothing.
///
/// Verified from the package on disk, not recalled: FluidAudio v0.5.1, Apache-2.0,
/// no NOTICE file (so §4(d) does not apply), and it carries three third-party
/// licences of its own in `ThirdPartyLicenses/` — fastcluster, NemoTextProcessing and
/// VBx — which travel with it and are named here too.
///
/// Apple's own SpeechAnalyzer needs no credit; it is part of the OS.
private struct Acknowledgements: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Acknowledgements")
                .font(.system(size: 18, weight: .semibold))

            Text("Speaker separation — telling apart who is speaking in a recording — uses FluidAudio by FluidInference, licensed under the Apache License 2.0.")
                .font(.system(size: 18))
                .fixedSize(horizontal: false, vertical: true)

            Text("FluidAudio includes fastcluster, NemoTextProcessing and VBx under their own licences.")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Link("github.com/FluidInference/FluidAudio",
                 destination: URL(string: "https://github.com/FluidInference/FluidAudio")!)
                .font(.system(size: 18))

            Link("Apache License 2.0",
                 destination: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!)
                .font(.system(size: 18))

            // ⚠️ REQUIRED, not courtesy. Lighthouse inherited this the moment Citadel
            // was linked. MIT requires the copyright notice AND the full permission
            // notice to be included in copies — a credit line does not satisfy it —
            // and Apache 2.0 §4 carries its own duty for SwiftNIO SSH underneath.
            // The full texts live in Attribution.swift and open from the link below.
            Divider().padding(.vertical, 4)

            Text("The Mac connection uses Citadel by Orlandos, licensed under the MIT License, which builds on SwiftNIO SSH by Apple under the Apache License 2.0.")
                .font(.system(size: 18))
                .fixedSize(horizontal: false, vertical: true)

            Text(Attribution.disclaimer)
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Link("github.com/orlandos-nl/Citadel",
                 destination: URL(string: "https://github.com/orlandos-nl/Citadel")!)
                .font(.system(size: 18))

            NavigationLink("Full licence texts") {
                LicenceTextsView()
            }
            .font(.system(size: 18))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The whole licence texts, because that is what MIT and Apache 2.0 actually ask for.
/// Ported from Shell Citadel with the content unchanged — the obligation is identical
/// and the texts are not ours to paraphrase.
private struct LicenceTextsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(Attribution.components) { component in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(component.name)
                            .font(.system(size: 18, weight: .semibold))
                        Text("\(component.license) · \(component.holder)")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                        Text(component.text)
                            .font(.system(size: 15, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .navigationTitle("Licences")
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showFeedback = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // App icon
                    if let icon = iconImage {
                        icon
                            .resizable()
                            .frame(width: 120, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 24))
                            .shadow(radius: 4)
                    }

                    // THE NAME, as locked 2026-08-20: "Lighthouse Memory Lockbox".
                    // 25 characters, so it fits Apple's 30-character app-name limit —
                    // the older "Lighthouse: The Memory Aide Lockbox" was 35 and never
                    // could have shipped.
                    Text("Lighthouse Memory Lockbox")
                        .font(.system(size: 28, weight: .bold))
                        .multilineTextAlignment(.center)

                    // The old subtitle read "The Memory Aide Lockbox" and is gone on
                    // purpose. This screen is user-facing, and the standing rule is
                    // that nothing user-facing may tell the customer something about
                    // THEMSELVES: an aide implies somebody needs helping, a lockbox
                    // implies nothing about the person. The line below says what the
                    // app DOES instead — which is the harder half of that rule, and
                    // the half that actually sells anything.

                    // ⚠️ BUILD NUMBER, COMMIT AND BUILD TIME — NOT JUST "1.0".
                    // This said `Version 1.0` until 2026-09-13, when build 87 was on his
                    // phone and he asked "where is 87 listed in the app?" and the answer
                    // was nowhere. The standard requires all of it, readable OUT LOUD off
                    // the device by someone who cannot see Xcode.
                    // → Workshop/BUILD-NUMBER-STANDARD.md
                    Text("Version \(appVersion) (\(BuildStamp.number))")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)

                    Text(BuildStamp.isStamped
                         ? "\(BuildStamp.commit) · \(BuildStamp.built)"
                         : "unstamped build")
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    Text("Your things are where you left them. Cards, codes, photos, notes, people and dates — kept in one place, on your devices, behind Face ID.")
                        .font(.system(size: 18))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)

                    Divider()
                        .padding(.horizontal, 40)

                    VStack(spacing: 8) {
                        Text("Built by Michael Fluharty")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 30)

                    Acknowledgements()
                        .padding(.horizontal, 30)

                    Button {
                        showFeedback = true
                    } label: {
                        Label("Send Feedback", systemImage: "envelope")
                            .font(.system(size: 18, weight: .semibold))
                            .padding(.horizontal, 30)
                            .padding(.vertical, 12)
                            .background(.blue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    Spacer()
                }
                .padding(.top, 30)
            }
            .resizingNavigationTitle("About")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 18))
                }
            }
            .sheet(isPresented: $showFeedback) {
                FeedbackView()
            }
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private var iconImage: Image? {
        guard let icon = appIcon else { return nil }
        #if canImport(UIKit)
        return Image(uiImage: icon)
        #else
        return Image(nsImage: icon)
        #endif
    }

    #if canImport(UIKit)
    private var appIcon: UIImage? {
        guard let iconsDictionary = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
              let primaryIconsDictionary = iconsDictionary["CFBundlePrimaryIcon"] as? [String: Any],
              let iconFiles = primaryIconsDictionary["CFBundleIconFiles"] as? [String],
              let lastIcon = iconFiles.last else {
            return nil
        }
        return UIImage(named: lastIcon)
    }
    #else
    private var appIcon: NSImage? {
        NSApp.applicationIconImage
    }
    #endif
}
