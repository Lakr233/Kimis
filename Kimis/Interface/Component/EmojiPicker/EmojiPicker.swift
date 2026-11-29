//
//  EmojiPicker.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/5/5.
//

import Combine
import UIKit

class EmojiPickerView: UIView, UISearchBarDelegate {
    let collectionView: UICollectionView
    static let lineSpacing: CGFloat = 4
    static let itemSpacing: CGFloat = 4

    let provider = EmojiProvider()

    let contentView = UIView()
    var rawDataSource = [EmojiSection]()
    @Published var searchText: String = ""
    let searchBar = UISearchBar()
    @Atomic var dataSource: [EmojiSection] = []

    var selectingEmoji: ((EmojiProvider.Emoji) -> Void)?

    var cancellable = Set<AnyCancellable>()

    init() {
        let alignedFlowLayout = AlignedCollectionViewFlowLayout(
            horizontalAlignment: .justified, verticalAlignment: .center,
        )
        alignedFlowLayout.scrollDirection = .vertical
        alignedFlowLayout.sectionInset = UIEdgeInsets()
        alignedFlowLayout.minimumInteritemSpacing = Self.itemSpacing
        alignedFlowLayout.minimumLineSpacing = Self.lineSpacing
        alignedFlowLayout.sectionHeadersPinToVisibleBounds = true
        collectionView = UICollectionView(
            frame: CGRect(),
            collectionViewLayout: alignedFlowLayout,
        )
        collectionView.register(
            EmojiPickerCell.self,
            forCellWithReuseIdentifier: EmojiPickerCell.cellId,
        )
        collectionView.register(
            EmojiPickerSectionHeader.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: EmojiPickerSectionHeader.headerId,
        )
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 8, bottom: 8, right: 8)
        collectionView.backgroundView = UIView()
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive

        super.init(frame: CGRect())

        // avoid stuff being draw at that triangle
        contentView.clipsToBounds = true
        collectionView.clipsToBounds = true

        addSubview(contentView)

        searchBar.backgroundColor = .clear
        searchBar.backgroundImage = UIImage()
        searchBar.placeholder = NSLocalizedString("Search Emoji", comment: "Placeholder in emoji picker search bar")
        searchBar.searchTextField.autocorrectionType = .no
        searchBar.searchTextField.autocapitalizationType = .none
        searchBar.delegate = self
        contentView.addSubview(searchBar)

        collectionView.dataSource = self
        collectionView.delegate = self

        contentView.addSubview(collectionView)

        $searchText
            .throttle(for: .seconds(0.5), scheduler: DispatchQueue.global(), latest: true)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] v in
                self?.buildSearchResultAndReload(for: v)
            }
            .store(in: &cancellable)

        prepareDataSource()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = bounds
        contentView.frame = bounds
        let searchBarHeight = searchBar.intrinsicContentSize.height
        searchBar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: searchBarHeight)
        collectionView.frame = CGRect(x: 0, y: searchBar.frame.maxY, width: bounds.width, height: max(0, bounds.height - searchBarHeight))
    }

    func searchBar(_: UISearchBar, textDidChange searchText: String) {
        self.searchText = searchText
    }
}

class EmojiPickerViewController: ViewController, UIPopoverPresentationControllerDelegate {
    let pickerView = EmojiPickerView()
    private lazy var keyboard = KeyboardOcclusion(in: view)

    init(sourceView: UIView, selectingEmoji: @escaping (EmojiProvider.Emoji) -> Void) {
        super.init(nibName: nil, bundle: nil)

        pickerView.selectingEmoji = { emoji in
            selectingEmoji(emoji)
            HapticGenerator.make(.light)
            self.dismiss(animated: true, completion: nil)
        }

        modalPresentationStyle = .popover
        preferredContentSize = CGSize(width: 400, height: 300)
        popoverPresentationController?.delegate = self
        popoverPresentationController?.sourceView = sourceView
        let padding: CGFloat = 4
        popoverPresentationController?.sourceRect = .init(
            x: -padding,
            y: -padding,
            width: sourceView.frame.width + padding * 2,
            height: sourceView.frame.height + padding * 2,
        )
        popoverPresentationController?.permittedArrowDirections = .any
        view.addSubview(pickerView)
        _ = keyboard
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    func adaptivePresentationStyle(
        for _: UIPresentationController,
        traitCollection _: UITraitCollection,
    ) -> UIModalPresentationStyle {
        .none
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let safeArea = view.safeAreaLayoutGuide.layoutFrame
        let overlap = keyboard.frame(in: safeArea)
        guard !overlap.isNull else {
            pickerView.frame = safeArea
            return
        }
        // UIKit normally repositions the popover for the keyboard. If the
        // keyboard still overlaps it, make the remaining results scrollable.
        let above = overlap.minY - safeArea.minY
        let below = safeArea.maxY - overlap.maxY
        pickerView.frame = CGRect(
            x: safeArea.minX,
            y: above >= below ? safeArea.minY : overlap.maxY,
            width: safeArea.width,
            height: max(above, below),
        )
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // release any circle ref from caller
        pickerView.selectingEmoji = { _ in }
    }
}
