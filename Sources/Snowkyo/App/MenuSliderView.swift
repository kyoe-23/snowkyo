import AppKit

/// 메뉴 안에 들어가는 '이름 + 조절기' 한 줄의 공통 배치
class MenuRowView: NSView {
    static let rowSize = NSSize(width: 270, height: 26)
    static let labelFrame = NSRect(x: 30, y: 4, width: 82, height: 18)
    static let controlFrame = NSRect(x: 114, y: 3, width: 140, height: 20)

    init(title: String, enabled: Bool) {
        super.init(frame: NSRect(origin: .zero, size: MenuRowView.rowSize))
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.menuFont(ofSize: 0)
        label.textColor = enabled ? .labelColor : .disabledControlTextColor
        label.frame = MenuRowView.labelFrame
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// '이름 + 슬라이더' 한 줄
final class MenuSliderView: MenuRowView {
    private let onChange: (Double) -> Void

    init(title: String, value: Double, range: ClosedRange<Double>,
         enabled: Bool = true, onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        super.init(title: title, enabled: enabled)
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
                              target: nil, action: nil)
        slider.frame = MenuRowView.controlFrame
        slider.controlSize = .small
        slider.isContinuous = true
        slider.isEnabled = enabled
        slider.target = self
        slider.action = #selector(changed(_:))
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func changed(_ sender: NSSlider) {
        onChange(sender.doubleValue)
    }
}

/// '이름 + 하나 고르는 버튼 묶음' 한 줄. 메뉴를 닫지 않고 바꿀 수 있다.
final class MenuSegmentView: MenuRowView {
    private let onChange: (Int) -> Void

    init(title: String, options: [String], selected: Int, onChange: @escaping (Int) -> Void) {
        self.onChange = onChange
        super.init(title: title, enabled: true)
        let control = NSSegmentedControl(labels: options, trackingMode: .selectOne, target: nil, action: nil)
        control.controlSize = .small
        control.segmentDistribution = .fillEqually
        control.selectedSegment = selected
        control.frame = MenuRowView.controlFrame
        control.target = self
        control.action = #selector(changed(_:))
        addSubview(control)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func changed(_ sender: NSSegmentedControl) {
        onChange(sender.selectedSegment)
    }
}
