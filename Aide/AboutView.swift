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
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

                    Text("Lighthouse")
                        .font(.system(size: 28, weight: .bold))

                    Text("The Memory Aide Lockbox")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)

                    Text("Version \(appVersion)")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)

                    Text("A personal vault for cards, codes, photos, and notes. Protected by Face ID.")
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
