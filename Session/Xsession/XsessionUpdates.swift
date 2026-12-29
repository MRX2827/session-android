// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit
import Lucide
import SessionUIKit
import SessionUtilitiesKit

// MARK: - XsessionUpdates

/// Looks for newer builds in the GitHub Releases of the repository this build came from
///
/// iOS doesn't allow an app to replace itself, so unlike on Android this can only tell the user about a new build and hand its `.ipa` over to
/// whatever they use to install it
enum XsessionUpdates {
    struct Release: Equatable {
        let build: Int
        let versionLabel: String
        let size: Int64
        let notes: String
        let downloadUrl: URL
        let pageUrl: URL
    }
    
    enum UpdateError: Error {
        case invalidResponse
    }
    
    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            let size: Int64
        }
        
        let tag_name: String
        let html_url: URL
        let draft: Bool
        let name: String?
        let body: String?
        let assets: [Asset]
    }
    
    static let assetName: String = "Xsession.ipa"
    private static let tagPrefix: String = "xsession-ios-build-"
    private static let maxSize: Int64 = (500 * 1024 * 1024)
    
    static var repository: String {
        return ((Bundle.main.infoDictionary?["XsessionRepository"] as? String) ?? "MRX2827/session-android")
    }
    static var installedBuild: Int {
        return ((Bundle.main.infoDictionary?["CFBundleVersion"] as? String).flatMap { Int($0) } ?? 0)
    }
    
    static func check() async throws -> Release? {
        guard let url: URL = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=30") else {
            throw UpdateError.invalidResponse
        }
        
        var request: URLRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        
        let (data, response): (Data, URLResponse) = try await URLSession(configuration: .ephemeral).data(for: request)
        
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.invalidResponse }
        
        return try newestRelease(from: data, installedBuild: installedBuild, repository: repository)
    }
    
    static func newestRelease(from data: Data, installedBuild: Int, repository: String) throws -> Release? {
        return try JSONDecoder()
            .decode([GitHubRelease].self, from: data)
            .compactMap { release -> Release? in
                guard
                    !release.draft,
                    release.tag_name.hasPrefix(tagPrefix),
                    let build: Int = Int(release.tag_name.dropFirst(tagPrefix.count)),
                    build > installedBuild,
                    release.html_url.host == "github.com",
                    let asset: GitHubRelease.Asset = release.assets.first(where: { $0.name == assetName }),
                    asset.size > 0 && asset.size <= maxSize,
                    /// Only accept a file which is served from this repository's own release
                    asset.browser_download_url.absoluteString.lowercased() ==
                        "https://github.com/\(repository)/releases/download/\(release.tag_name)/\(assetName)".lowercased()
                else { return nil }
                
                return Release(
                    build: build,
                    versionLabel: ((release.name ?? "").isEmpty ? "\(build)" : String((release.name ?? "").prefix(40))),
                    size: asset.size,
                    notes: (release.body ?? "")
                        .split(separator: "\n")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("[") }
                        .map { line -> String in
                            let clean: String = line
                                .replacingOccurrences(of: "**", with: "")
                                .replacingOccurrences(of: "`", with: "")
                            
                            return String((clean.hasPrefix("- ") || clean.hasPrefix("* ") ? "• \(clean.dropFirst(2))" : clean).prefix(220))
                        }
                        .prefix(3)
                        .joined(separator: "\n"),
                    downloadUrl: asset.browser_download_url,
                    pageUrl: release.html_url
                )
            }
            .max { $0.build < $1.build }
    }
}

// MARK: - XsessionUpdateAnnouncer

/// Checks for a new build when the app is opened and shows a banner if there is one
@MainActor final class XsessionUpdateAnnouncer {
    static let shared: XsessionUpdateAnnouncer = XsessionUpdateAnnouncer()
    private static let minimumCheckInterval: TimeInterval = (10 * 60)
    
    private var lastCheck: Date?
    private var dismissedBuild: Int?
    private var checkTask: Task<Void, Never>?
    private weak var banner: XsessionUpdateBanner?
    
    func checkOnForeground(using dependencies: Dependencies) {
        guard
            dependencies[cache: .general].userExists,
            lastCheck.map({ Date().timeIntervalSince($0) > XsessionUpdateAnnouncer.minimumCheckInterval }) != false
        else { return }
        
        lastCheck = Date()
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            guard
                let release: XsessionUpdates.Release = try? await XsessionUpdates.check(),
                !Task.isCancelled,
                let self = self,
                release.build != self.dismissedBuild,
                let window: UIWindow = dependencies[singleton: .appContext].mainWindow
            else { return }
            
            self.showBanner(for: release, in: window, using: dependencies)
        }
    }
    
    private func showBanner(for release: XsessionUpdates.Release, in window: UIWindow, using dependencies: Dependencies) {
        banner?.removeFromSuperview()
        
        let banner: XsessionUpdateBanner = XsessionUpdateBanner(release: release) { [weak self] shouldOpen in
            self?.dismissedBuild = release.build
            
            guard shouldOpen else { return }
            
            dependencies[singleton: .appContext].frontMostViewController?
                .present(XsessionUpdateSheet(release: release), animated: true)
        }
        self.banner = banner
        banner.show(in: window)
    }
}

// MARK: - XsessionUpdateBanner

final class XsessionUpdateBanner: UIView {
    private let onDismiss: (Bool) -> Void
    
    init(release: XsessionUpdates.Release, onDismiss: @escaping (Bool) -> Void) {
        self.onDismiss = onDismiss
        super.init(frame: .zero)
        
        themeBackgroundColor = .backgroundSecondary
        themeBorderColor = .value(.primary, alpha: 0.4)
        layer.borderWidth = 1
        layer.cornerRadius = 25
        
        let header: XsessionSheetHeader = XsessionSheetHeader(
            icon: Lucide.image(icon: .download, size: 22),
            title: "xsessionUpdateAvailable".localized(),
            subtitle: release.localizedVersion
        )
        
        let notesLabel: UILabel = UILabel()
        notesLabel.font = .systemFont(ofSize: Values.smallFontSize)
        notesLabel.themeTextColor = .textPrimary
        notesLabel.numberOfLines = 4
        notesLabel.text = (release.notes.isEmpty ? "xsessionUpdateBannerFallback".localized() : release.notes)
        
        let laterButton: UIButton = UIButton(type: .system)
        laterButton.setTitle("xsessionUpdateLater".localized(), for: .normal)
        laterButton.setThemeTitleColor(.textSecondary, for: .normal)
        laterButton.addTarget(self, action: #selector(laterTapped), for: .touchUpInside)
        
        let openButton: XsessionPrimaryButton = XsessionPrimaryButton()
        openButton.setTitle("xsessionUpdateOpen".localized(), for: .normal)
        openButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)
        
        let buttons: UIStackView = UIStackView(arrangedSubviews: [laterButton, openButton])
        buttons.axis = .horizontal
        buttons.distribution = .fillEqually
        buttons.spacing = Values.smallSpacing
        
        let stackView: UIStackView = UIStackView(arrangedSubviews: [header, notesLabel, buttons])
        stackView.axis = .vertical
        stackView.spacing = 12
        addSubview(stackView)
        stackView.pin(to: self, withInset: Values.mediumSpacing)
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure("Use init(release:onDismiss:) instead.")
    }
    
    func show(in window: UIWindow) {
        window.addSubview(self)
        pin(.leading, to: .leading, of: window, withInset: Values.mediumSpacing)
        pin(.trailing, to: .trailing, of: window, withInset: -Values.mediumSpacing)
        pin(.bottom, to: .bottom, of: window.safeAreaLayoutGuide, withInset: -Values.smallSpacing)
        window.layoutIfNeeded()
        
        alpha = 0
        transform = CGAffineTransform(translationX: 0, y: (bounds.height + Values.mediumSpacing))
        UIView.animate(withDuration: 0.39, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
            self.alpha = 1
            self.transform = .identity
        })
    }
    
    private func close(opening: Bool) {
        isUserInteractionEnabled = false
        UIView.animate(
            withDuration: 0.23,
            delay: 0,
            options: [.curveEaseIn],
            animations: {
                self.alpha = 0
                self.transform = CGAffineTransform(translationX: 0, y: self.bounds.height)
            },
            completion: { _ in
                self.removeFromSuperview()
                self.onDismiss(opening)
            }
        )
    }
    
    @objc private func laterTapped() { close(opening: false) }
    @objc private func openTapped() { close(opening: true) }
}

// MARK: - XsessionUpdateSheet

final class XsessionUpdateSheet: UIViewController {
    private enum State {
        case checking
        case upToDate
        case available(XsessionUpdates.Release)
        case failed
    }
    
    private var state: State { didSet { render() } }
    private var checkTask: Task<Void, Never>?
    
    private lazy var headerView: XsessionSheetHeader = XsessionSheetHeader(
        icon: Lucide.image(icon: .download, size: 22),
        title: "xsessionUpdateTitle".localized(),
        subtitle: nil
    )
    private let spinner: UIActivityIndicatorView = UIActivityIndicatorView(style: .medium)
    private let statusLabel: UILabel = UILabel()
    private let detailLabel: UILabel = UILabel()
    private let primaryButton: XsessionPrimaryButton = XsessionPrimaryButton()
    private let closeButton: UIButton = UIButton(type: .system)
    
    // MARK: - Initialization
    
    init(release: XsessionUpdates.Release? = nil) {
        self.state = (release.map { .available($0) } ?? .checking)
        super.init(nibName: nil, bundle: nil)
        
        modalPresentationStyle = .pageSheet
        sheetPresentationController?.detents = [.medium()]
        sheetPresentationController?.prefersGrabberVisible = true
        sheetPresentationController?.preferredCornerRadius = 30
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure("Use init(release:) instead.")
    }
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.themeBackgroundColor = .backgroundPrimary
        
        statusLabel.font = .boldSystemFont(ofSize: Values.mediumFontSize)
        statusLabel.themeTextColor = .textPrimary
        statusLabel.numberOfLines = 0
        detailLabel.font = .systemFont(ofSize: Values.smallFontSize)
        detailLabel.themeTextColor = .textSecondary
        detailLabel.numberOfLines = 0
        spinner.hidesWhenStopped = true
        
        let statusStack: UIStackView = UIStackView(arrangedSubviews: [spinner, statusLabel])
        statusStack.axis = .horizontal
        statusStack.spacing = Values.smallSpacing
        
        let cardStack: UIStackView = UIStackView(arrangedSubviews: [statusStack, detailLabel])
        cardStack.axis = .vertical
        cardStack.spacing = Values.smallSpacing
        
        let card: UIView = UIView()
        card.themeBackgroundColor = .backgroundSecondary
        card.layer.cornerRadius = 17
        card.addSubview(cardStack)
        cardStack.pin(to: card, withInset: Values.mediumSpacing)
        
        primaryButton.addTarget(self, action: #selector(primaryTapped), for: .touchUpInside)
        closeButton.setTitle("xsessionUpdateClose".localized(), for: .normal)
        closeButton.setThemeTitleColor(.textSecondary, for: .normal)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        
        let stackView: UIStackView = UIStackView(arrangedSubviews: [headerView, card, primaryButton, closeButton])
        stackView.axis = .vertical
        stackView.spacing = Values.mediumSpacing
        view.addSubview(stackView)
        stackView.pin(.top, to: .top, of: view.safeAreaLayoutGuide, withInset: Values.largeSpacing)
        stackView.pin(.leading, to: .leading, of: view, withInset: Values.mediumSpacing)
        stackView.pin(.trailing, to: .trailing, of: view, withInset: -Values.mediumSpacing)
        
        render()
        XsessionMotion.animateEntrance([headerView, card, primaryButton, closeButton])
        
        if case .checking = state { check() }
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        checkTask?.cancel()
    }
    
    // MARK: - Content
    
    private func check() {
        state = .checking
        checkTask = Task { [weak self] in
            do {
                let release: XsessionUpdates.Release? = try await XsessionUpdates.check()
                self?.state = (release.map { .available($0) } ?? .upToDate)
            }
            catch {
                guard !Task.isCancelled else { return }
                
                self?.state = .failed
            }
        }
    }
    
    private func render() {
        guard isViewLoaded else { return }
        
        var status: String = ""
        var detail: String = ""
        var action: String?
        var isChecking: Bool = false
        headerView.subtitleLabel.isHidden = true
        
        switch state {
            case .checking:
                status = "xsessionCheckingUpdates".localized()
                isChecking = true
                
            case .upToDate: status = "xsessionUpdateCurrent".localized()
            case .available(let release):
                status = "xsessionUpdateAvailable".localized()
                detail = [release.notes, "xsessionUpdateIosInstructions".localized()]
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n\n")
                action = "download".localized()
                headerView.subtitleLabel.text = release.localizedVersion
                headerView.subtitleLabel.isHidden = false
                
            case .failed:
                status = "xsessionUpdateCheckFailed".localized()
                action = "xsessionUpdateRetry".localized()
        }
        
        statusLabel.text = status
        detailLabel.text = detail
        detailLabel.isHidden = detail.isEmpty
        primaryButton.setTitle(action, for: .normal)
        primaryButton.isHidden = (action == nil)
        
        if isChecking { spinner.startAnimating() }
        else { spinner.stopAnimating() }
    }
    
    // MARK: - Interaction
    
    @objc private func primaryTapped() {
        switch state {
            case .checking, .upToDate: break
            case .failed: check()
            case .available(let release): open(release)
        }
    }
    
    @objc private func closeTapped() { dismiss(animated: true) }
    
    /// SideStore and AltStore can install the build directly, otherwise open the release so the user can download it
    private func open(_ release: XsessionUpdates.Release) {
        let installerUrl: URL? = ["sidestore", "altstore"]
            .compactMap { scheme -> URL? in
                var components: URLComponents = URLComponents()
                components.scheme = scheme
                components.host = "install"
                components.queryItems = [URLQueryItem(name: "url", value: release.downloadUrl.absoluteString)]
                
                return components.url
            }
            .first { UIApplication.shared.canOpenURL($0) }
        
        UIApplication.shared.open(installerUrl ?? release.pageUrl)
    }
}

// MARK: - Convenience

private extension XsessionUpdates.Release {
    var localizedVersion: String {
        return "xsessionUpdateBannerVersion"
            .put(key: "version", value: versionLabel)
            .put(key: "size", value: Format.fileSize(UInt(size)))
            .localized()
    }
}
