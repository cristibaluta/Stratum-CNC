//
//  OperationDropDelegate.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 24.08.2026.
//

import SwiftUI

struct OperationDropDelegate: DropDelegate {
    let target: OperationData

    @Binding var operations: [OperationData]
    @Binding var draggedOperation: OperationData?

    func dropEntered(info: DropInfo) {
        guard let draggedOperation else {
            return
        }

        guard draggedOperation.id != target.id else {
            return
        }

        guard
            let fromIndex = operations.firstIndex(
                where: { $0.id == draggedOperation.id }
            ),
            let toIndex = operations.firstIndex(
                where: { $0.id == target.id }
            )
        else {
            return
        }

        withAnimation(.easeInOut(duration: 0.15)) {
            operations.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex
                    ? toIndex + 1
                    : toIndex
            )
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedOperation = nil
        return true
    }
}
