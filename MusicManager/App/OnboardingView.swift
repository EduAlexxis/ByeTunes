import SwiftUI
import UniformTypeIdentifiers


// MARK: - OnboardingView
struct OnboardingView: View {

    @ObservedObject var manager: DeviceManager
    @Binding var isComplete: Bool

    @State private var showingPairingPicker = false
    @State private var showingOnDevicePairing = false
    @State private var showingManual = false
    @State private var isWideScreen = false
    @State private var isConnecting = false
    @State private var statusMessage = ""
    @State private var showError = false
    @State private var animateContent = false
    @State private var startPulse = false

    private enum Screen {
        case choose
        case pairThis
        case file
    }

    @State private var screen: Screen = OnDevicePairing.isSupported ? .choose : .file

    @State private var choice: Screen = .pairThis

    private var canChoose: Bool { OnDevicePairing.isSupported }

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width >= 700
            let tight = !isWide && geo.size.height < 760
            ZStack {
                LinearGradient(
                    gradient: Gradient(colors: [Color(.systemBackground), Color(.secondarySystemBackground)]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                if isWide {
                    HStack(spacing: 48) {
                        fullHeader(iconSize: 112)
                            .frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 0) {
                            screenContent(tight: false, includesActions: true)
                        }
                        .padding(28)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 24)
                                .fill(Color(.systemBackground))
                                .shadow(color: .black.opacity(0.05), radius: 20, x: 0, y: 10)
                        )
                        .frame(maxWidth: 480)
                    }
                    .padding(.horizontal, 40)
                } else {
                    VStack(spacing: 0) {
                        header(iconSize: tight ? 48 : 84, tight: tight)
                            .padding(.top, (tight ? 12 : 28) + max(0, 28 - geo.safeAreaInsets.top))
                            .padding(.bottom, tight ? 16 : 28)
                        if screen == .choose {
                            Spacer(minLength: 0)
                            chooseContent(includesActions: false)
                                .padding(.horizontal, tight ? 20 : 24)
                            Spacer(minLength: 0)
                            Spacer(minLength: 0)
                        } else {
                            ScrollView {
                                screenContent(tight: tight, includesActions: false)
                                    .padding(.horizontal, tight ? 20 : 24)
                                    .padding(.bottom, 16)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .scrollsOnlyWhenNeeded()
                        }
                        Group {
                            if screen == .choose {
                                continueButton
                            } else {
                                actions
                            }
                        }
                        .padding(.horizontal, tight ? 20 : 24)
                        .padding(.top, 10)
                        .padding(.bottom, 12)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.22), value: screen)
            .overlay {
                if isWide && showingManual {
                    ZStack {
                        Color.black.opacity(0.3)
                            .ignoresSafeArea()
                            .onTapGesture { showingManual = false }
                            .transition(.opacity)
                        ManualPairingSheet(
                            folder: DeviceManager.manualFolderName,
                            fileName: manager.manualPairingFileName,
                            onCheck: { checkManualFile() },
                            onClose: { showingManual = false }
                        )
                        .frame(maxWidth: 460)
                        .background(Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 24, x: 0, y: 10)
                        .padding(24)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                }
            }
            .animation(.easeInOut(duration: 0.22), value: showingManual)
            .onAppear { isWideScreen = isWide }
            .onChange(of: isWide) { isWideScreen = $0 }
        }
        .onAppear {
            animateContent = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                startPulse = true
            }
        }
        .sheet(isPresented: $showingPairingPicker) {
            DocumentPicker(types: [.data, .xml, .propertyList, .item]) { url in
                handlePairingImport(url: url)
            }
        }
        .sheet(isPresented: $showingOnDevicePairing) {
            OnDevicePairingSheet()
        }
        .sheet(isPresented: Binding(get: { showingManual && !isWideScreen }, set: { showingManual = $0 })) {
            ManualPairingSheet(
                folder: DeviceManager.manualFolderName,
                fileName: manager.manualPairingFileName,
                onCheck: { checkManualFile() }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard screen == .file, !isConnecting, manager.manualPairingFileURL() != nil else { return }
            checkManualFile()
        }
        .onChange(of: manager.heartbeatReady, perform: { ready in
            if ready {
                isConnecting = false
                showError = false
                withAnimation {
                    isComplete = true
                }
                MobileDataMode.shared.actionFinished()
            }
        })
        .onChange(of: manager.connectionStatus, perform: { newStatus in
            if isConnecting {
                statusMessage = newStatus
                if newStatus.contains("Failed") || newStatus.contains("Invalid") || newStatus.contains("Lost") {
                    isConnecting = false
                    showError = true
                }
            }
        })
    }

    // MARK: - Header
    @ViewBuilder
    private func header(iconSize: CGFloat, tight: Bool) -> some View {
        if tight {
            HStack(spacing: 14) {
                Image("AppIconImage")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: iconSize, height: iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.23))
                    .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ByeTunes")
                        .font(.system(size: 28, weight: .bold))
                    Text("Sync music directly to your iPhone")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
        } else {
            fullHeader(iconSize: iconSize)
        }
    }

    private func fullHeader(iconSize: CGFloat) -> some View {
        VStack(spacing: 16) {
            Image("AppIconImage")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: iconSize, height: iconSize)
                .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.23))
                .shadow(color: .black.opacity(0.12), radius: 16, x: 0, y: 8)
                .scaleEffect(startPulse ? 1.04 : 1.0)
                .animation(
                    Animation.easeInOut(duration: 2.2).repeatForever(autoreverses: true),
                    value: startPulse
                )

            VStack(spacing: 6) {
                Text("ByeTunes")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(0.4)
                Text("Sync music directly to your iPhone")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .scaleEffect(animateContent ? 1 : 0.85)
        .opacity(animateContent ? 1 : 0)
        .animation(.spring(response: 0.6, dampingFraction: 0.72), value: animateContent)
        .padding(.horizontal, 24)
    }

    // MARK: - Screens
    @ViewBuilder
    private func screenContent(tight: Bool, includesActions: Bool) -> some View {
        switch screen {
        case .choose:
            chooseContent(includesActions: includesActions)
        case .pairThis, .file:
            detailContent(tight: tight, includesActions: includesActions)
        }
    }

    private func chooseContent(includesActions: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("How do you want to connect?")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.leading, 4)

            optionCard(
                .pairThis,
                title: "Pair This iPhone",
                subtitle: "No computer needed",
                icon: "iphone.gen3.radiowaves.left.and.right",
                recommended: true
            )
            optionCard(
                .file,
                title: "I have an RP Pairing file",
                subtitle: "From your computer",
                icon: "doc.fill",
                recommended: false
            )

            if includesActions {
                continueButton
                    .padding(.top, 6)
            }
        }
    }

    private var continueButton: some View {
        Button {
            screen = choice
            statusMessage = ""
            showError = false
        } label: {
            Text("Continue")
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
        .buttonStyle(.plain)
    }

    private func optionCard(_ target: Screen, title: String, subtitle: String, icon: String, recommended: Bool) -> some View {
        Button {
            choice = target
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.accentColor)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if recommended {
                        Text("RECOMMENDED")
                            .font(.caption2.weight(.bold))
                            .tracking(0.6)
                            .foregroundColor(.accentColor)
                    }
                    Text(title)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: choice == target ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(choice == target ? .accentColor : Color(.systemGray3))
            }
            .padding(.vertical, 18)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color(.systemBackground))
                    .shadow(color: .black.opacity(0.06), radius: 10, x: 0, y: 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(choice == target ? Color.accentColor : Color(.systemGray5), lineWidth: choice == target ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var steps: [String] {
        switch screen {
        case .pairThis:
            return [
                "Connect to your Tunnel VPN",
                "Tap Pair This iPhone, then open Settings, Privacy & Security, Developer Mode",
                "Tap Pair with ByeTunes and type the PIN"
            ]
        default:
            return [
                "Export \(manager.expectedPairingFileDescription) from your computer",
                "Transfer the file to this iPhone",
                "Connect to your Tunnel VPN",
                "Tap Import below"
            ]
        }
    }

    private func detailContent(tight: Bool, includesActions: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if canChoose {
                Button {
                    screen = .choose
                    statusMessage = ""
                    showError = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.footnote.weight(.bold))
                        Text("Back")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(isConnecting)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(screen == .pairThis ? "Pair This iPhone" : "Import a pairing file")
                    .font(.title3.weight(.bold))
                Text(screen == .pairThis ? "No computer needed." : "This only needs to be done once.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, text in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.footnote.weight(.bold))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color(.systemGray5)))
                        Text(text)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }

            if screen == .file {
                Button {
                    showingManual = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.plus")
                        Text("Add the file manually")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }

            if includesActions {
                actions
                    .padding(.top, 6)
            }
        }
    }

    private func checkManualFile() {
        guard let url = manager.manualPairingFileURL() else {
            statusMessage = "No \(manager.manualPairingFileName) found in the \(DeviceManager.manualFolderName) folder."
            showError = true
            return
        }
        handlePairingImport(url: url)
        if manager.hasValidExpectedPairingFile {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if !statusMessage.isEmpty {
                HStack(spacing: 10) {
                    if isConnecting {
                        ProgressView().scaleEffect(0.8)
                    }
                    Text(statusMessage)
                        .font(.subheadline)
                        .foregroundColor(showError ? .red : .primary)
                        .multilineTextAlignment(.leading)
                        .animation(.easeInOut, value: statusMessage)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                if screen == .pairThis {
                    showingOnDevicePairing = true
                } else {
                    showingPairingPicker = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: screen == .pairThis ? "iphone.gen3.radiowaves.left.and.right" : "arrow.up.doc.fill")
                    Text(screen == .pairThis ? "Pair This iPhone" : "Import \(manager.expectedPairingFileTitle)")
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
            .disabled(isConnecting)
            .opacity(isConnecting ? 0.65 : 1)

            if showError && manager.hasValidExpectedPairingFile {
                Button {
                    retryConnection()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.clockwise")
                        Text("Retry Connection")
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
                .disabled(isConnecting)
            }
        }
    }

    // MARK: - Pairing Import
    func handlePairingImport(url: URL?) {
        guard let url = url else { return }
        do {
            try manager.importPairingFile(from: url)
            isConnecting = true
            statusMessage = "Connecting..."
            showError = false
            manager.startHeartbeat(userInitiated: true) { success in
                if success { return }
                DispatchQueue.main.async {
                    isConnecting = false
                    statusMessage = manager.connectionStatus
                    showError = true
                }
            }
        } catch {
            statusMessage = error.localizedDescription
            showError = true
        }
    }

    func retryConnection() {
        isConnecting = true
        statusMessage = "Connecting..."
        showError = false
        manager.startHeartbeat(forceReconnect: !manager.shouldKeepTunnel, userInitiated: true) { success in
            if success { return }
            DispatchQueue.main.async {
                isConnecting = false
                statusMessage = manager.connectionStatus
                showError = true
            }
        }
    }
}


// MARK: - StepRow
struct StepRow: View {
    let number: String
    let text: String
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(Color(.systemGray6))
                        .frame(width: 28, height: 28)
                    Text(number)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.primary)
                }
                if !isLast {
                    Rectangle()
                        .fill(Color(.systemGray5))
                        .frame(width: 2, height: 22)
                        .padding(.vertical, 3)
                }
            }

            Text(text)
                .font(.subheadline)
                .foregroundColor(.primary)
                .padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()
        }
    }
}

private extension View {
    @ViewBuilder
    func scrollsOnlyWhenNeeded() -> some View {
        if #available(iOS 16.4, *) {
            scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }
}

private struct ManualPairingSheet: View {
    let folder: String
    let fileName: String
    let onCheck: () -> Void
    var onClose: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    var body: some View {
        if onClose != nil {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Add the file manually")
                        .font(.title3.weight(.bold))
                    Spacer()
                    Button {
                        close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.bold))
                            .foregroundColor(.secondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color(.systemGray5)))
                    }
                    .buttonStyle(.plain)
                }
                content
            }
            .padding(24)
        } else {
            NavigationStack {
                ScrollView {
                    content
                        .padding(20)
                }
                .navigationTitle("Add the file manually")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { close() }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepBlock(1, "Name the file exactly") {
                HStack {
                    Text(fileName)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button {
                        UIPasteboard.general.string = fileName
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.subheadline)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemGray6)))
            }

            stepBlock(2, "Save it in the Files app at") {
                Text("On My iPhone › ByeTunes › \(folder)")
                    .font(.subheadline.weight(.semibold))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemGray6)))
            }

            stepBlock(3, "Come back and check") {
                Button {
                    close()
                    onCheck()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                        Text("Check for File")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor))
                }
            }
        }
    }

    private func stepBlock<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                content()
            }
        }
    }
}
