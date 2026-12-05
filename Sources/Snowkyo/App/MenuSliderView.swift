import AppKit

/// 메뉴 안에 들어가는 '이름 + 슬라이더' 한 줄
final class MenuSliderView: NSView {
    private let label: NSTextField
    private let slider: NSSlider
    private let onChange: (Double) -> Void

    init(title: String, value: Double, range: ClosedRange<Double>,
         enabled: Bool = true, onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        label = NSTextField(labelWithString: title)
        slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
                          target: nil, action: nil)
        super.init(frame: NSRect(x: 0, y: 0, width: 270, height: 26))

        label.font = NSFont.menuFont(ofSize: 0)
        label.textColor = enabled ? .labelColor : .disabledControlTextColor
        label.frame = NSRect(x: 30, y: 4, width: 82, height: 18)
        label.lineBreakMode = .byTruncatingTail

        slider.frame = NSRect(x: 114, y: 3, width: 140, height: 20)
        slider.controlSize = .small
        slider.isContinuous = true
        slider.isEnabled = enabled
        slider.target = self
        slider.action = #selector(changed(_:))

        addSubview(label)
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func changed(_ sender: NSSlider) {
        onChange(sender.doubleValue)
    }
}
