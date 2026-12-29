// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.
//
// stringlint:disable

import UIKit
import SessionUIKit

/// Shared look and motion of the Xsession sheets
@MainActor enum XsessionMotion {
    /// Views fade and slide in one after another
    static func animateEntrance(_ views: [UIView]) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        
        for (index, view) in views.enumerated() {
            view.alpha = 0
            view.transform = CGAffineTransform(translationX: 0, y: 11)
            
            UIView.animate(
                withDuration: 0.28,
                delay: (Double(index) * 0.032),
                options: [.curveEaseOut, .allowUserInteraction],
                animations: {
                    view.alpha = 1
                    view.transform = .identity
                }
            )
        }
    }
}

final class XsessionPrimaryButton: UIButton {
    override var isEnabled: Bool { didSet { updateAppearance() } }
    override var isHighlighted: Bool { didSet { alpha = (isHighlighted ? 0.7 : 1) } }
    
    init() {
        super.init(frame: .zero)
        
        titleLabel?.font = .boldSystemFont(ofSize: Values.mediumFontSize)
        titleLabel?.adjustsFontSizeToFitWidth = true
        layer.cornerRadius = 15
        set(.height, to: 50)
        setThemeTitleColor(.sessionButton_primaryFilledText, for: .normal)
        setThemeTitleColor(.textSecondary, for: .disabled)
        updateAppearance()
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure("Use init() instead.")
    }
    
    private func updateAppearance() {
        themeBackgroundColor = (isEnabled ? .primary : .backgroundSecondary)
    }
}

final class XsessionSheetHeader: UIStackView {
    let subtitleLabel: UILabel = UILabel()
    
    init(icon: UIImage?, title: String, subtitle: String?) {
        super.init(frame: .zero)
        
        let iconView: UIImageView = UIImageView(image: icon?.withRenderingMode(.alwaysTemplate))
        iconView.themeTintColor = .primary
        iconView.contentMode = .center
        iconView.themeBackgroundColor = .value(.primary, alpha: 0.16)
        iconView.layer.cornerRadius = 15
        iconView.set(.width, to: 44)
        iconView.set(.height, to: 44)
        
        let titleLabel: UILabel = UILabel()
        titleLabel.font = .boldSystemFont(ofSize: Values.largeFontSize)
        titleLabel.themeTextColor = .textPrimary
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        titleLabel.text = title
        
        subtitleLabel.font = .systemFont(ofSize: Values.smallFontSize)
        subtitleLabel.themeTextColor = .textSecondary
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = (subtitle == nil)
        
        let labels: UIStackView = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        labels.axis = .vertical
        labels.spacing = 2
        
        axis = .horizontal
        alignment = .center
        spacing = 12
        addArrangedSubview(iconView)
        addArrangedSubview(labels)
    }
    
    required init(coder: NSCoder) {
        preconditionFailure("Use init(icon:title:subtitle:) instead.")
    }
}
