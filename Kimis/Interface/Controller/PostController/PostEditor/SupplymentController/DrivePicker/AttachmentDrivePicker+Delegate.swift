//
//  AttachmentDrivePicker+Delegate.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/9.
//

import UIKit

private let kDefaultCellSize: CGFloat = 100

extension AttachmentDrivePicker: UIScrollViewDelegate, UICollectionViewDelegate, UICollectionViewDelegateFlowLayout {
    func makeDataSource() -> DataSource {
        let dataSource = DataSource(
            collectionView: collectionView,
            cellProvider: { [weak self] collectionView, indexPath, id ->
                UICollectionViewCell? in
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: AttachmentCell.cellId,
                    for: indexPath,
                ) as! AttachmentCell
                if let item = self?.items[id] {
                    cell.configure(item)
                }
                cell.setSelection(self?.selection[id] != nil)
                return cell
            },
        )
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard kind == UICollectionView.elementKindSectionFooter else {
                return nil
            }
            let view = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: LoadMoreFooterButton.cellId,
                for: indexPath,
            ) as? LoadMoreFooterButton
            view?.picker = self
            return view
        }
        return dataSource
    }

    func resetSnapshot() {
        var snapshot = Snapshot()
        snapshot.appendSections([.main])
        dataSource?.apply(snapshot, animatingDifferences: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard thumbnailsEnabled, pagination.canAutoload else { return }
        let offset = scrollView.contentOffset

        if scrollView.contentSize.height > scrollView.frame.height,
           offset.y + scrollView.frame.height > scrollView.contentSize.height + 50
        {
            loadMore()
        }
    }

    func collectionView(_ collectionView: UICollectionView, layout _: UICollectionViewLayout, sizeForItemAt _: IndexPath) -> CGSize {
        let width = collectionView.frame.width - collectionView.contentInset.horizontal
        guard width > kDefaultCellSize * 2 else {
            return .init(width: kDefaultCellSize, height: kDefaultCellSize)
        }
        let items = Int(width / kDefaultCellSize)
//        let padding = IH.preferredPadding(usingWidth: width)
        let padding: CGFloat = 10
        // resolve function
        // -> cellSize * items + padding * (items - 1) = width
        let cellSize = (width - padding * CGFloat(items - 1)) / CGFloat(items)
        return CGSize(width: cellSize, height: cellSize)
    }

    func collectionView(_ collectionView: UICollectionView, layout _: UICollectionViewLayout, referenceSizeForFooterInSection _: Int) -> CGSize {
        if collectionView.numberOfSections != 1 || !pagination.hasMore {
            return .zero
        }
        var size = LoadMoreFooterButton.buttonSize
        size.height += 10 * 2 // layout padding for each cell: 10pt
        return size
    }

    func collectionView(_: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        HapticGenerator.make(.selectionChanged)
        guard let id = dataSource?.itemIdentifier(for: indexPath),
              let item = items[id],
              let cell = collectionView.cellForItem(at: indexPath) as? AttachmentCell
        else { return }
        let selected = selection[id] != nil
        selection[id] = selected ? nil : item.attachment
        cell.setSelection(!selected)
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        withUIKitAnimation {
            if let cell = collectionView.cellForItem(at: indexPath) {
                cell.transform = .init(scaleX: 0.95, y: 0.95)
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        withUIKitAnimation {
            if let cell = collectionView.cellForItem(at: indexPath) {
                cell.transform = .identity
            }
        }
    }

    func collectionView(_: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt _: IndexPath) {
        if thumbnailsEnabled { (cell as? AttachmentCell)?.startThumbnail() }
    }

    func collectionView(_: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt _: IndexPath) {
        (cell as? AttachmentCell)?.stopThumbnail()
    }
}
