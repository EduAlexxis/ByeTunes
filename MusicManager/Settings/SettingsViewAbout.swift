import SwiftUI
import UniformTypeIdentifiers

// MARK: - About
extension SettingsView {
    var supportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SUPPORT")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            VStack(spacing: 0) {
                Button {
                    openURL(URL(string: "https://buymeacoffee.com/EduAlexxis")!)
                } label: {
                    HStack {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Buy Me a Coffee")
                                .font(.body)
                                .foregroundColor(.primary)
                            Text("Support ByeTunes development")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                            .foregroundColor(Color(.systemGray3))
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                }

                Divider().padding(.leading, 44)

                HStack(alignment: .top) {
                    Image(systemName: "heart.fill")
                        .font(.body)
                        .foregroundColor(.pink)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Supporters")
                            .font(.body)
                            .foregroundColor(.primary)

                        if !supportersLoaded {
                            ProgressView()
                                .scaleEffect(0.7)
                                .frame(height: 20)
                        } else if supporters.isEmpty {
                            Text("Be the first to support!")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            FlowLayout(spacing: 6) {
                                ForEach(supporters, id: \.self) { name in
                                    Text(name)
                                        .font(.caption)
                                        .fontWeight(.medium)
                                        .foregroundColor(.primary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Color(.systemGray6))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    Spacer()
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
            }
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(.systemGray5), lineWidth: 1)
            )
            .task {
                await fetchSupporters()
            }
        }
    }

    var settingsUpdateSubtitle: String {
        guard let settingsUpdate else { return "Tap to check for updates" }
        if let progress = updateDownloader.progress {
            return "Downloading \(Int(progress * 100))%"
        }
        return settingsUpdate.ipaURL != nil ? "Tap to download the update" : "Tap to download the latest release"
    }

    var aboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ABOUT")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            VStack(spacing: 0) {
                Button {
                    if let settingsUpdate {
                        if settingsUpdate.ipaURL != nil {
                            Task { await updateDownloader.downloadAndShare(settingsUpdate) }
                        } else {
                            openURL(settingsUpdate.releaseURL)
                        }
                    } else {
                        checkForSettingsUpdate()
                    }
                } label: {
                    HStack {
                        Image(systemName: "info.circle")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppEdition.fullName)
                                .font(.body)
                                .foregroundColor(.primary)

                            Text(settingsUpdateSubtitle)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        if isCheckingForUpdate || updateDownloader.isDownloading {
                            ProgressView()
                        } else {
                            Text(settingsUpdate.map { "Update \($0.version)" } ?? AppEdition.displayVersion)
                                .font(.subheadline)
                                .foregroundColor(settingsUpdate == nil ? .secondary : .accentColor)
                        }
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .disabled(isCheckingForUpdate)

                Divider().padding(.leading, 56)

                HStack {
                    Image(systemName: "music.note")
                        .font(.body)
                        .foregroundColor(.primary)
                        .frame(width: 28)

                    Text("Music Formats")
                        .font(.body)

                    Spacer()

                    Text("MP3, FLAC, M4A, WAV, Opus")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)

                Divider().padding(.leading, 56)

                HStack {
                    Image(systemName: "bell.badge")
                        .font(.body)
                        .foregroundColor(.primary)
                        .frame(width: 28)

                    Text("Ringtone Formats")
                        .font(.body)

                    Spacer()

                    Text("M4R, MP3 (iOS 16-18)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
            }
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(.systemGray5), lineWidth: 1)
            )
        }
    }

    var creditsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CREDITS")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            VStack(spacing: 0) {
                settingsLink(.credits) {
                    HStack {
                        Image(systemName: "person.2.fill")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Credits")
                                .font(.body)
                                .foregroundColor(.primary)
                            Text("The people behind \(AppEdition.fullName)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(Color(.systemGray3))
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                }
            }
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(.systemGray5), lineWidth: 1)
            )
        }
    }

    var dangerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("DANGER ZONE")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            Button {
                showingDeleteAlert = true
            } label: {
                HStack {
                    Image(systemName: "trash.fill")
                        .font(.body)
                        .foregroundColor(.red)
                        .frame(width: 28)

                    Text("Delete Music Library")
                        .font(.body)
                        .foregroundColor(.red)

                    Spacer()
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color(.systemGray5), lineWidth: 1)
                )
            }
        }
    }
}
