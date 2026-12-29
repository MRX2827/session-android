// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit
import Lucide
import SessionUIKit
import SessionMessagingKit
import SessionUtilitiesKit

/// The bottom sheet used to change the text of a message which was already sent
final class EditMessageSheet: UIViewController, UITextViewDelegate {
    private let cellViewModel: MessageViewModel
    private let mnemonic: String?
    private let dependencies: Dependencies
    private let originalText: String
    private var isSaving: Bool = false
    
    private var trimmedText: String { textView.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    
    // MARK: - UI
    
    private lazy var headerView: XsessionSheetHeader = XsessionSheetHeader(
        icon: Lucide.image(icon: .pencil, size: 22),
        title: "xsessionEditMessage".localized(),
        subtitle: nil
    )
    
    private lazy var cancelButton: UIButton = {
        let result: UIButton = UIButton(type: .system)
        result.setTitle("cancel".localized(), for: .normal)
        result.titleLabel?.font = .systemFont(ofSize: Values.mediumFontSize)
        result.setThemeTitleColor(.textSecondary, for: .normal)
        result.setContentCompressionResistancePriority(.required, for: .horizontal)
        result.setContentHuggingPriority(.required, for: .horizontal)
        result.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        
        return result
    }()
    
    private lazy var textView: UITextView = {
        let result: UITextView = UITextView()
        result.font = .systemFont(ofSize: Values.mediumFontSize)
        result.themeTextColor = .textPrimary
        result.themeTintColor = .primary
        result.themeBackgroundColor = .textBox_background
        result.themeBorderColor = .primary
        result.layer.borderWidth = 1
        result.layer.cornerRadius = 17
        result.textContainerInset = UIEdgeInsets(top: 14, left: 12, bottom: 14, right: 12)
        result.text = originalText
        result.delegate = self
        result.accessibilityIdentifier = "Edit message input box"
        result.accessibilityLabel = "xsessionMessageText".localized()
        
        return result
    }()
    
    private lazy var errorLabel: UILabel = {
        let result: UILabel = UILabel()
        result.font = .systemFont(ofSize: Values.smallFontSize)
        result.themeTextColor = .danger
        result.numberOfLines = 0
        result.isHidden = true
        
        return result
    }()
    
    private lazy var saveButton: XsessionPrimaryButton = {
        let result: XsessionPrimaryButton = XsessionPrimaryButton()
        result.setTitle("save".localized(), for: .normal)
        result.accessibilityIdentifier = "Save edited message"
        result.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
        result.isEnabled = false
        
        return result
    }()
    
    // MARK: - Initialization
    
    init(cellViewModel: MessageViewModel, mnemonic: String?, using dependencies: Dependencies) {
        self.cellViewModel = cellViewModel
        self.mnemonic = mnemonic
        self.dependencies = dependencies
        self.originalText = (cellViewModel.rawBody ?? "")
        
        super.init(nibName: nil, bundle: nil)
        
        modalPresentationStyle = .pageSheet
        sheetPresentationController?.detents = [.medium(), .large()]
        sheetPresentationController?.prefersGrabberVisible = true
        sheetPresentationController?.preferredCornerRadius = 30
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure("Use init(cellViewModel:mnemonic:using:) instead.")
    }
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.themeBackgroundColor = .backgroundPrimary
        
        let headerStack: UIStackView = UIStackView(arrangedSubviews: [headerView, cancelButton])
        headerStack.axis = .horizontal
        headerStack.alignment = .center
        headerStack.spacing = Values.smallSpacing
        
        let stackView: UIStackView = UIStackView(arrangedSubviews: [headerStack, textView, errorLabel, saveButton])
        stackView.axis = .vertical
        stackView.spacing = Values.mediumSpacing
        view.addSubview(stackView)
        
        stackView.pin(.top, to: .top, of: view.safeAreaLayoutGuide, withInset: Values.largeSpacing)
        stackView.pin(.leading, to: .leading, of: view, withInset: Values.mediumSpacing)
        stackView.pin(.trailing, to: .trailing, of: view, withInset: -Values.mediumSpacing)
        stackView.bottomAnchor
            .constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -Values.mediumSpacing)
            .isActive = true
        
        XsessionMotion.animateEntrance([headerStack, textView, saveButton])
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textView.becomeFirstResponder()
    }
    
    func textViewDidChange(_ textView: UITextView) {
        errorLabel.isHidden = true
        updateSaveButton()
    }
    
    private func updateSaveButton() {
        saveButton.isEnabled = (!isSaving && !trimmedText.isEmpty && trimmedText != originalText)
    }
    
    // MARK: - Interaction
    
    @objc private func cancelTapped() { dismiss(animated: true) }
    
    @objc private func saveTapped() {
        let text: String = trimmedText
        
        guard !isSaving, !text.isEmpty, text != originalText else { return }
        
        /// Never let the recovery password be sent by accident
        if let mnemonic: String = mnemonic, !mnemonic.isEmpty, text.contains(mnemonic) {
            return showError("xsessionEditRecoveryPhrase".localized())
        }
        
        setSaving(true)
        
        Task(priority: .userInitiated) { @MainActor [weak self, cellViewModel, dependencies] in
            do {
                try await MessageSender.sendEdit(
                    interactionId: cellViewModel.id,
                    threadId: cellViewModel.threadId,
                    threadVariant: cellViewModel.threadVariant,
                    expectedEditedAtMs: cellViewModel.xsessionEditedAtMs,
                    body: text,
                    using: dependencies
                )
                self?.setSaving(false)
                self?.dismiss(animated: true)
            }
            catch {
                self?.setSaving(false)
                
                switch error {
                    case MessageEditError.tooLong: self?.showError("xsessionEditTooLong".localized())
                    case MessageEditError.unavailable: self?.showError("xsessionEditUnavailable".localized())
                    default:
                        Log.error(.conversation, "Failed to send a message edit due to error: \(error).")
                        self?.showError("xsessionEditFailed".localized())
                }
            }
        }
    }
    
    private func setSaving(_ saving: Bool) {
        isSaving = saving
        isModalInPresentation = saving
        textView.isEditable = !saving
        cancelButton.isEnabled = !saving
        saveButton.setTitle((saving ? "xsessionSavingEdit" : "save").localized(), for: .normal)
        updateSaveButton()
    }
    
    private func showError(_ text: String) {
        errorLabel.text = text
        errorLabel.isHidden = false
        XsessionMotion.animateEntrance([errorLabel])
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
