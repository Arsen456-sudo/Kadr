import UIKit
import SwiftUI
import Charts

final class StatisticsController: UIViewController {
    private let store: LocalStore
    private let profileID: UUID
    private let includePrivate: Bool
    private var days = 7
    private var showsPublications = false
    private let backdrop = StatisticsBackdropView()
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let total = makeLabel(.largeTitle)
    private let summaryTitle = makeLabel(.subheadline, color: .secondaryLabel)
    private let comparison = makeLabel(.subheadline)
    private let rhythm = makeLabel(.headline)
    private let chartTitle = makeLabel(.headline)
    private let source = makeLabel(.footnote)
    private let activeDays = makeLabel(.title2)
    private let peak = makeLabel(.title2)
    private let videoLabel = makeLabel(.subheadline)
    private let photoLabel = makeLabel(.subheadline)
    private var counters: [UILabel] = []
    private var chart: UIHostingController<StatisticsActivityChart>!
    private var mix: UIHostingController<StatisticsContentChart>!
    private var refreshWork: DispatchWorkItem?
    init(store: LocalStore, profileID: UUID, includePrivate: Bool) {
        self.store = store; self.profileID = profileID; self.includePrivate = includePrivate
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(store:profileID:includePrivate:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = L("Статистика"); view.overrideUserInterfaceStyle = .dark
        backdrop.pin(to: view)
        let appearance = UINavigationBarAppearance(); appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navigationItem.standardAppearance = appearance; navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance; navigationItem.largeTitleDisplayMode = .never
        scroll.pin(to: view); scroll.alwaysBounceVertical = true
        scroll.topEdgeEffect.style = .soft; scroll.bottomEdgeEffect.style = .soft
        setContentScrollView(scroll, for: .all)
        content.axis = .vertical; content.spacing = 20; content.translatesAutoresizingMaskIntoConstraints = false; scroll.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -36),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        let period = UISegmentedControl(items: [L("7 днів"), L("30 днів"), L("90 днів")]); period.selectedSegmentIndex = 0
        period.accessibilityLabel = L("Період статистики")
        period.addAction(UIAction { [weak self, weak period] _ in
            guard let self, let period else { return }; self.days = [7, 30, 90][period.selectedSegmentIndex]; self.reload()
        }, for: .valueChanged)
        content.addArrangedSubview(period)
        rhythm.textColor = UIColor.white.withAlphaComponent(0.7)
        content.addArrangedSubview(rhythm)
        content.addArrangedSubview(summaryTitle); content.setCustomSpacing(4, after: summaryTitle)
        total.font = .preferredFont(forTextStyle: .largeTitle).withTraits(.traitBold); total.accessibilityTraits = .updatesFrequently
        total.accessibilityIdentifier = "statistics.total"
        content.addArrangedSubview(total); content.setCustomSpacing(6, after: total)
        comparison.textColor = .secondaryLabel; content.addArrangedSubview(comparison)

        let chartStack = UIStackView(); chartStack.axis = .vertical; chartStack.spacing = 16
        chartStack.addArrangedSubview(chartTitle)
        if includePrivate {
            let metric = UISegmentedControl(items: [L("Перегляди"), L("Публікації")]); metric.selectedSegmentIndex = 0
            metric.accessibilityLabel = L("Показник графіка")
            metric.addAction(UIAction { [weak self, weak metric] _ in
                guard let self, let metric else { return }; self.showsPublications = metric.selectedSegmentIndex == 1; self.reload()
            }, for: .valueChanged)
            chartStack.addArrangedSubview(metric)
        } else { showsPublications = true }
        chart = UIHostingController(rootView: StatisticsActivityChart(points: [], publications: false, tint: .cyan))
        addChild(chart); chart.view.backgroundColor = .clear; chartStack.addArrangedSubview(chart.view); chart.didMove(toParent: self)
        chart.view.heightAnchor.constraint(equalToConstant: 240).isActive = true
        let chartHint = makeLabel(.caption1, text: L("Торкнися графіка, щоб побачити день і точне значення."), color: .secondaryLabel)
        chartStack.addArrangedSubview(chartHint)
        content.addArrangedSubview(card(chartStack))

        let insights = UIStackView(arrangedSubviews: [statBlock(L("Активних днів"), value: activeDays), statBlock(L("Максимум за день"), value: peak)])
        insights.distribution = .fillEqually; insights.spacing = 16; content.addArrangedSubview(card(insights))
        content.addArrangedSubview(makeLabel(.title3, text: L("Профіль зараз")))
        let specifications = [(L("Публікації"), "square.grid.2x2"), (L("Уподобання"), "heart"), (L("Підписники"), "person.2"), (L("Коментарі"), "bubble.left")]
        for row in 0..<2 {
            let pair = UIStackView(); pair.distribution = .fillEqually; pair.spacing = 12
            for index in (row * 2)..<(row * 2 + 2) {
                let count = makeLabel(.title2); count.font = .preferredFont(forTextStyle: .title2).withTraits(.traitBold)
                count.accessibilityIdentifier = "statistics.counter.\(index)"; counters.append(count)
                let heading = makeLabel(.subheadline, text: specifications[index].0, color: .secondaryLabel)
                let icon = UIImageView(image: AppSymbol.image(specifications[index].1)); icon.tintColor = .kadrPeach
                icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
                let iconRow = UIStackView(arrangedSubviews: [icon, UIView()]); iconRow.alignment = .leading
                let stack = UIStackView(arrangedSubviews: [iconRow, count, heading]); stack.axis = .vertical; stack.spacing = 9
                pair.addArrangedSubview(card(stack))
            }
            content.addArrangedSubview(pair)
        }
        let distribution = UIStackView(); distribution.axis = .vertical; distribution.spacing = 18
        distribution.addArrangedSubview(makeLabel(.headline, text: L("Формати публікацій")))
        mix = UIHostingController(rootView: StatisticsContentChart(videos: 0, photos: 0))
        addChild(mix); mix.view.backgroundColor = .clear; mix.didMove(toParent: self)
        NSLayoutConstraint.activate([mix.view.widthAnchor.constraint(equalToConstant: 128), mix.view.heightAnchor.constraint(equalToConstant: 128)])
        videoLabel.textColor = .cyan; photoLabel.textColor = UIColor(red: 1, green: 0.65, blue: 0.48, alpha: 1)
        let legend = UIStackView(arrangedSubviews: [videoLabel, photoLabel]); legend.axis = .vertical; legend.spacing = 14
        let mixRow = UIStackView(arrangedSubviews: [mix.view!, legend]); mixRow.spacing = 24; mixRow.alignment = .center
        distribution.addArrangedSubview(mixRow); content.addArrangedSubview(card(distribution)); mix.didMove(toParent: self)
        source.textColor = .secondaryLabel; content.addArrangedSubview(source)
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: AppSymbol.image("info.circle"), primaryAction: UIAction { [weak self] _ in
            self?.showMessage(L("Перегляди — різні матеріали, які ти дивився протягом дня. Повторні паузи не збільшують лічильник. Один матеріал у різні дні враховується щодня. Публікації згруповані за датою створення; без дати вони є тільки в загальному лічильнику. Профіль зараз показує наявні дані, а не приріст за період. Насиченість фону залежить від переглядів і публікацій за обрані дні."), title: L("Як читати статистику"))
        })
        NotificationCenter.default.addObserver(self, selector: #selector(dataChanged), name: .kadrLocalDidChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(dataChanged), name: .kadrCloudDidChange, object: store)
        reload()
    }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); reload() }
    @objc private func dataChanged() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in guard let self, self.view.window != nil else { return }; self.reload() }
        refreshWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
    private func reload() {
        guard isViewLoaded, chart != nil else { return }
        let own = includePrivate && store.active?.id == profileID
        let posts = (own ? store.state.clips : store.allClips).filter { $0.authorID == profileID && $0.isDraft != true && (own || !$0.settings.onlyMe) }
        let account = own ? store.studio : AccountStudio()
        let snapshot = StatisticsSnapshot.make(days: days, watchedPostsByDay: account.dailyWatchedPosts ?? [:], lastWatches: account.watches.mapValues(\.updatedAt), publicationDates: posts.compactMap(\.createdAt))
        let color = backdrop.apply(level: snapshot.activityLevel, animated: view.window != nil)
        rhythm.text = snapshot.rhythm
        let publications = showsPublications || !own
        summaryTitle.text = publications ? L("Публікацій за період") : L("Переглянуто за період")
        total.text = (publications ? snapshot.published : snapshot.watched).formatted()
        comparison.text = snapshot.changeDescription(publications: publications)
        chartTitle.text = publications ? L("Публікації за днями") : L("Переглянуті матеріали за днями")
        chart.rootView = StatisticsActivityChart(points: snapshot.points, publications: publications, tint: Color(uiColor: color))
        let visibleActivity = snapshot.points.filter { publications ? $0.published > 0 : $0.watched > 0 }
        activeDays.text = "\(visibleActivity.count) / \(days)"
        peak.text = (snapshot.points.map { publications ? $0.published : $0.watched }.max() ?? 0).formatted()
        let values = [posts.count, posts.reduce(0) { $0 + store.likes($1) }, store.people(followersOf: profileID).count, posts.reduce(0) { $0 + store.comments($1).count }]
        for (label, value) in zip(counters, values) { label.text = value.formatted() }
        let photos = posts.filter(\.isPhoto).count
        let videos = posts.count - photos
        mix.rootView = StatisticsContentChart(videos: videos, photos: photos)
        videoLabel.text = L("Відео · %1$@", videos.formatted()); photoLabel.text = L("Фото · %1$@", photos.formatted())
        source.text = store.isCloudEnabled ? L("Поточні дані, завантажені на цей пристрій. Повна серверна аналітика охоплення ще не підключена.") : L("Статистика цього пристрою.")
        if own { source.text! += L(" Перегляди рахуються окремо для кожного дня; власні чернетки не входять до публікацій.") }
        if snapshot.hasLegacyHistory { source.text! += L(" Старі записи містять лише останній перегляд матеріалу, тому давні дні можуть бути неповними.") }
    }
    private func statBlock(_ title: String, value: UILabel) -> UIStackView {
        value.font = .preferredFont(forTextStyle: .title2).withTraits(.traitBold)
        let stack = UIStackView(arrangedSubviews: [value, makeLabel(.caption1, text: title, color: .secondaryLabel)]); stack.axis = .vertical; stack.spacing = 6; return stack
    }
    private func card(_ child: UIView) -> UIView {
        let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        material.layer.cornerRadius = 26; material.layer.cornerCurve = .continuous; material.clipsToBounds = true
        child.pin(to: material.contentView, insets: .init(top: 20, leading: 18, bottom: 20, trailing: 18))
        return material
    }
    deinit { refreshWork?.cancel(); NotificationCenter.default.removeObserver(self) }
}

private struct StatisticsActivityChart: SwiftUI.View {
    let points: [StatisticsDay]
    let publications: Bool
    let tint: Color
    @State private var selection: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func value(_ point: StatisticsDay) -> Int { publications ? point.published : point.watched }
    private var selected: StatisticsDay? {
        guard let selection else { return nil }; return points.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }
    var body: some SwiftUI.View {
        let ticks = StatisticsSnapshot.axisTicks(maximum: points.map(value).max() ?? 0)
        Chart {
            ForEach(points) { point in
                BarMark(x: .value(L("День"), point.date, unit: .day), y: .value(L("Кількість"), value(point)))
                    .foregroundStyle(LinearGradient(colors: [tint, tint.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                    .cornerRadius(3)
                    .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue("\(value(point))")
            }
            if let selected {
                RuleMark(x: .value(L("Обраний день"), selected.date, unit: .day))
                    .foregroundStyle(.white.opacity(0.35))
                    .annotation(position: .top, alignment: .center, overflowResolution: .init(x: .fit, y: .disabled)) {
                        Text("\(selected.date.formatted(.dateTime.day().month(.abbreviated))) · \(value(selected))")
                            .font(.caption.bold()).padding(7).background(.regularMaterial, in: Capsule())
                    }
            }
        }
        .chartYScale(domain: 0...(ticks.last ?? 1))
        .chartYAxis { AxisMarks(position: .leading, values: ticks) { _ in AxisGridLine().foregroundStyle(.white.opacity(0.10)); AxisValueLabel() } }
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: points.count > 30 ? 21 : points.count > 7 ? 7 : 1)) { _ in AxisValueLabel(format: points.count <= 7 ? .dateTime.day() : .dateTime.day().month(.abbreviated)) } }
        .chartXSelection(value: $selection)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: points)
        .chartPlotStyle { $0.padding(.top, 24) }
        .environment(\.locale, Locale.autoupdatingCurrent)
        .preferredColorScheme(.dark)
        .overlay {
            if points.allSatisfy({ value($0) == 0 }) {
                VStack(spacing: 6) { Image(systemName: "chart.bar"); Text(L("Поки немає даних за цей період")).font(.caption) }
                    .foregroundStyle(.secondary).allowsHitTesting(false)
            }
        }
    }
}

private struct StatisticsContentChart: SwiftUI.View {
    let videos: Int
    let photos: Int
    var body: some SwiftUI.View {
        ZStack {
            if videos + photos == 0 { Circle().stroke(.white.opacity(0.12), lineWidth: 14).padding(8) }
            else {
                Chart {
                    if videos > 0 { SectorMark(angle: .value(L("Відео"), videos), innerRadius: .ratio(0.75), angularInset: 3).foregroundStyle(.cyan) }
                    if photos > 0 { SectorMark(angle: .value(L("Фото"), photos), innerRadius: .ratio(0.75), angularInset: 3).foregroundStyle(Color(red: 1, green: 0.65, blue: 0.48)) }
                }
                .chartLegend(.hidden)
            }
            Text((videos + photos).formatted()).font(.title2.bold()).foregroundStyle(.white)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Формати публікацій"))
        .accessibilityValue(L("Відео: %1$@, фото: %2$@", videos, photos))
    }
}

private final class StatisticsBackdropView: UIView {
    private let base = CAGradientLayer()
    private let energy = CAGradientLayer()
    private var level: CGFloat = 0
    override init(frame: CGRect) {
        super.init(frame: frame); isUserInteractionEnabled = false
        base.startPoint = .zero; base.endPoint = CGPoint(x: 1, y: 1)
        energy.startPoint = CGPoint(x: 0.5, y: 0); energy.endPoint = CGPoint(x: 0.5, y: 1)
        energy.locations = [0, 0.6, 1]
        layer.addSublayer(base); layer.addSublayer(energy); _ = apply(level: 0, animated: false)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    @discardableResult func apply(level: Double, animated: Bool) -> UIColor {
        let value = CGFloat(min(1, max(0, level))); self.level = value
        let eased = value * value * (3 - 2 * value)
        let accent = UIColor(red: 0.38 + eased * 0.30, green: 0.72 - eased * 0.20, blue: 0.84 + eased * 0.08, alpha: 1)
        CATransaction.begin()
        if animated && !UIAccessibility.isReduceMotionEnabled { CATransaction.setAnimationDuration(0.45); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut)) }
        else { CATransaction.setDisableActions(true) }
        base.colors = [UIColor(red: 0.08 + eased * 0.08, green: 0.12 - eased * 0.04, blue: 0.18 + eased * 0.10, alpha: 1).cgColor,
                       UIColor(red: 0.06 + eased * 0.14, green: 0.09 - eased * 0.03, blue: 0.14 + eased * 0.16, alpha: 1).cgColor]
        energy.colors = [accent.withAlphaComponent(0).cgColor, accent.withAlphaComponent(0.28).cgColor,
                         UIColor(red: 0.5 + eased * 0.45, green: 0.30 + eased * 0.10, blue: 0.65 - eased * 0.30, alpha: 0.85).cgColor]
        energy.opacity = value == 0 ? 0 : 1
        layoutLayers(); CATransaction.commit(); return accent
    }
    override func layoutSubviews() {
        super.layoutSubviews(); CATransaction.begin(); CATransaction.setDisableActions(true); layoutLayers(); CATransaction.commit()
    }
    private func layoutLayers() {
        base.frame = bounds
        let height = max(1, bounds.height * 0.72 * level)
        energy.frame = CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
    }
}
