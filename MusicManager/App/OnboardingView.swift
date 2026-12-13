//
//  OnboardingView.swift
//  ByeTunes
//

import SwiftUI

struct OnboardingView: View {
    @ObservedObject var manager: DeviceManager
    @Binding var isComplete: Bool
    @State private var isActivating = false
    @State private var showError = false
    @State private var statusMessage = ""
    @State private var hasActivatedOnce = false

    private let iconSize: CGFloat = 74

    // MARK: - Body
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ScrollView(.vertical) {
                VStack(spacing: 12) {
                    header(iconSize: iconSize, tight: isActivating)

                    if isActivating {
                        VStack(spacing: 8) {
                            ProgressView()
                                .scaleEffect(1.2)
                                .padding(.bottom, 4)
                            Text(statusMessage)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .animation(.easeInOut, value: statusMessage)
                        }
                        .padding(.horizontal, 20)
                    } else {
                        introText
                            .padding(.horizontal, 20)

                        if !hasActivatedOnce {
                            Button {
                                activate()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "shield.lefthalf.filled")
                                    Text("Activate Sandbox Escape")
                                }
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    RoundedRectangle(cornerRadius: 16)
                                        .fill(Color.accentColor)
                                        .shadow(color: Color.accentColor.opacity(0.28), radius: 10, x: 0, y: 5)
                                )
                            }
                            .padding(.horizontal, 20)
                        }

                        if showError {
                            Button {
                                activate()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.clockwise")
                                    Text("Retry")
                                }
                                .font(.headline)
                                .foregroundColor(.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 16)
                                        .fill(Color.accentColor.opacity(0.10))
                                )
                            }
                            .padding(.horizontal, 20)
                        }

                        if hasActivatedOnce && !showError {
                            Text("✓ Sandbox escape is active. You can now manage your music library without a VPN.")
                                .font(.subheadline)
                                .foregroundColor(.green)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                        }
                    }
                }
                .padding(.vertical, 40)
            }
            Spacer()
        }
        .background(Color(.systemGroupedBackground))
        .onReceive(DeviceManager.shared.$connectionStatus) { newStatus in
            guard !hasActivatedOnce else { return }
            if isActivating {
                statusMessage = newStatus
                if newStatus == "Connected" {
                    isActivating = false
                    showError = false
                    hasActivatedOnce = true
                    isComplete = true
                } else if newStatus.contains("failed") || newStatus.contains("Failed") {
                    isActivating = false
                    showError = true
                }
            }
        }
    }

    // MARK: - Header
    @ViewBuilder
    private func header(iconSize: CGFloat, tight: Bool) -> some View {
        if tight {
            HStack(spacing: 14) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text("ByeTunes")
                    .font(.title2.weight(.bold))
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "music.note.list")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text("ByeTunes")
                    .font(.largeTitle.weight(.bold))
            }
        }
    }

    private var introText: some View {
        VStack(spacing: 12) {
            Text("Manage your iPhone's music library")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            Text("ByeTunes uses a sandbox escape to read and write your music library directly. No VPN needed, no computer required.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Activation
    private func activate() {
        showError = false
        isActivating = true
        statusMessage = "Connecting..."
        DeviceManager.shared.connectForUserAction { _ in }
    }
}
