/*
 * Bittorrent Client using Qt and libtorrent.
 * Copyright (C) 2026  Aleksei Chistiakov (alexalok)
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License
 * as published by the Free Software Foundation; either version 2
 * of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
 *
 * In addition, as a special exception, the copyright holders give permission to
 * link this program with the OpenSSL project's "OpenSSL" library (or with
 * modified versions of it that use the same license as the "OpenSSL" library),
 * and distribute the linked executables. You must obey the GNU General Public
 * License in all respects for all of the code used other than "OpenSSL".  If you
 * modify file(s), you may extend this exception to your version of the file(s),
 * but you are not obligated to do so. If you do not wish to do so, delete this
 * exception statement from your version.
 */

#import <Cocoa/Cocoa.h>
#include <objc/message.h>

#include <memory>

#include <QAccessible>
#include <QApplication>
#include <QLibraryInfo>
#include <QSortFilterProxyModel>
#include <QStandardItemModel>
#include <QTableView>
#include <QTableWidget>
#include <QTest>
#include <QTreeView>
#include <QVersionNumber>

#include "gui/macosaccessibility.h"

namespace
{
    id nativeElement(const QAccessible::Id accessibleId)
    {
        return reinterpret_cast<id (*)(id, SEL, QAccessible::Id)>(objc_msgSend)(
            NSClassFromString(@"QMacAccessibilityElement"), sel_registerName("elementWithId:"), accessibleId);
    }

    // Qt versions from 6.9.1 to 6.12.0 clean up the cache when they release native rows.
    bool hasNativeCacheCleanup()
    {
        return [NSClassFromString(@"QMacAccessibilityElement")
            respondsToSelector:sel_registerName("removeElementsFromCache:")];
    }

    // Older Qt versions do not cache tree cells or delete collapsed ones during the layout.
    bool keepsCollapsedCells()
    {
        return QLibraryInfo::version() >= QVersionNumber(6, 9, 2);
    }
}

class TestMacAccessibility final : public QObject
{
    Q_OBJECT

private slots:
    void initTestCase() const
    {
        const Class cls = NSClassFromString(@"QMacAccessibilityElement");
        if (!cls
            || ![cls respondsToSelector:sel_registerName("elementWithId:")]
            || ![cls instancesRespondToSelector:@selector(accessibilitySelectedChildren)])
        {
            QSKIP("Qt Cocoa accessibility bridge does not support these native regressions");
        }

        MacUtils::initializeAccessibilityWorkaround();
        MacUtils::initializeAccessibilityWorkaround();
    }

    void selectedChildren() const
    {
        if (!hasNativeCacheCleanup())
            QSKIP("Qt Cocoa accessibility bridge has no native cache cleanup");

        QTableWidget table(2, 3);
        table.setSelectionBehavior(QAbstractItemView::SelectRows);
        table.selectRow(0);
        table.show();
        QApplication::processEvents();
        QAccessible::setActive(true);
        auto *iface = QAccessible::queryAccessibleInterface(&table);
        const auto tableId = QAccessible::uniqueId(iface);
        const Class cls = NSClassFromString(@"QMacAccessibilityElement");
        QVERIFY(cls);
        id native = reinterpret_cast<id (*)(id, SEL, QAccessible::Id)>(objc_msgSend)(
            cls, sel_registerName("elementWithId:"), tableId);
        QVERIFY(native);
        for (int iteration = 0; iteration < 3; ++iteration)
        {
            @autoreleasepool
            {
                NSArray *rows = [native accessibilityRows];
                QCOMPARE(rows.count, 2UL);
                NSArray *cells = [rows[0] accessibilityChildren];
                QCOMPARE(cells.count, 3UL);
                // Creating selected native cells replaces unresolved placeholders.
                NSArray *selected = [native accessibilitySelectedChildren];
                QCOMPARE(selected.count, 3UL);
                QCOMPARE(QAccessible::accessibleInterface(tableId), iface);
                QVERIFY(iface->isValid());
            }
            table.setRowCount(0);
            table.setRowCount(2);
            table.selectRow(0);
            QApplication::processEvents();
        }
    }

    void insertedRowsPreserveCellInterfaces_data() const
    {
        QTest::addColumn<bool>("useTreeView");
        QTest::newRow("table") << false;
        QTest::newRow("tree-with-proxy") << true;
    }

    void insertedRowsPreserveCellInterfaces() const
    {
        if (!hasNativeCacheCleanup())
            QSKIP("Qt Cocoa accessibility bridge has no native cache cleanup");

        QFETCH(bool, useTreeView);
        QStandardItemModel model(2, 3);
        model.setData(model.index(0, 0), QStringLiteral("Retained cell"));
        QSortFilterProxyModel proxy;
        proxy.setSourceModel(&model);
        std::unique_ptr<QAbstractItemView> view;
        QAccessibleInterface *iface = nullptr;
        QAccessibleInterface *cell = nullptr;
        QAccessible::Id cellId = 0;
        QAccessible::Id tableId = 0;
        id native = nil;

        @autoreleasepool
        {
            if (useTreeView)
                view = std::make_unique<QTreeView>();
            else
                view = std::make_unique<QTableView>();
            view->setModel(&proxy);
            view->setSelectionBehavior(QAbstractItemView::SelectRows);
            view->show();
            QApplication::processEvents();
            view->selectionModel()->select(proxy.index(0, 0), QItemSelectionModel::Select | QItemSelectionModel::Rows);
            QAccessible::setActive(true);
            iface = QAccessible::queryAccessibleInterface(view.get());
            QVERIFY(iface);
            tableId = QAccessible::uniqueId(iface);
            cell = iface->tableInterface()->cellAt(0, 0);
            QVERIFY(cell);
            cellId = QAccessible::uniqueId(cell);
            const Class cls = NSClassFromString(@"QMacAccessibilityElement");
            QVERIFY(cls);
            native = reinterpret_cast<id (*)(id, SEL, QAccessible::Id)>(objc_msgSend)(
                cls, sel_registerName("elementWithId:"), tableId);
            QVERIFY(native);
            NSArray *selected = [native accessibilitySelectedChildren];
            QCOMPARE(selected.count, 3UL);
        }
        for (int iteration = 0; iteration < 10; ++iteration)
        {
            @autoreleasepool
            {
                // Rebuilding native rows releases the old row and its real cells.
                QVERIFY(model.insertRow(0));
                view->doItemsLayout();
                // Cocoa omits offscreen cells from accessibilitySelectedChildren.
                view->scrollTo(proxy.index(iteration + 1, 0));
            }
            QCOMPARE(QAccessible::accessibleInterface(cellId), cell);
            QVERIFY(cell->isValid());
            QCOMPARE(iface->tableInterface()->cellAt(iteration + 1, 0), cell);

            @autoreleasepool
            {
                NSArray *selected = [native accessibilitySelectedChildren];
                QCOMPARE(selected.count, 3UL);
                QCOMPARE(QString::fromNSString([selected[0] accessibilityTitle]), QStringLiteral("Retained cell"));
                NSArray *rows = [native accessibilityRows];
                // Real native cells must be recreated at their current position.
                QVERIFY([selected[0] accessibilityParent] == rows[iteration + 1]);
            }
            QCOMPARE(QAccessible::accessibleInterface(cellId), cell);
            QCOMPARE(iface->tableInterface()->rowCount(), iteration + 3);
        }

        @autoreleasepool
        {
            model.clear();
        }
        QVERIFY(!QAccessible::accessibleInterface(cellId));
        @autoreleasepool
        {
            view.reset();
        }
        QVERIFY(!QAccessible::accessibleInterface(tableId));
    }

    void removedRowsRecreateNativeCells() const
    {
        if (!hasNativeCacheCleanup())
            QSKIP("Qt Cocoa accessibility bridge has no native cache cleanup");

        std::unique_ptr<QTableWidget> table;
        QAccessibleInterface *iface = nullptr;
        QAccessibleInterface *cell = nullptr;
        QAccessible::Id cellId = 0;
        id native = nil;
        @autoreleasepool
        {
            table = std::make_unique<QTableWidget>(3, 3);
            table->setSelectionBehavior(QAbstractItemView::SelectRows);
            table->resize(640, 480);
            table->show();
            QApplication::processEvents();
            table->selectRow(2);
            table->scrollTo(table->model()->index(2, 0));
            QAccessible::setActive(true);
            iface = QAccessible::queryAccessibleInterface(table.get());
            QVERIFY(iface);
            cell = iface->tableInterface()->cellAt(2, 0);
            QVERIFY(cell);
            cellId = QAccessible::uniqueId(cell);
            const Class cls = NSClassFromString(@"QMacAccessibilityElement");
            QVERIFY(cls);
            native = reinterpret_cast<id (*)(id, SEL, QAccessible::Id)>(objc_msgSend)(
                cls, sel_registerName("elementWithId:"), QAccessible::uniqueId(iface));
            QVERIFY(native);
            QCOMPARE([[native accessibilitySelectedChildren] count], 3UL);
        }
        @autoreleasepool
        {
            table->removeRow(0);
        }
        QCOMPARE(QAccessible::accessibleInterface(cellId), cell);
        @autoreleasepool
        {
            NSArray *selected = [native accessibilitySelectedChildren];
            QCOMPARE(selected.count, 3UL);
            NSArray *rows = [native accessibilityRows];
            QCOMPARE(rows.count, 2UL);
            // The cached old position was 2, now outside the native row array.
            QVERIFY([selected[0] accessibilityParent] == rows[1]);
            table->insertColumn(3);
            table->removeColumn(3);
        }
        QCOMPARE(QAccessible::accessibleInterface(cellId), cell);
        QCOMPARE(iface->tableInterface()->cellAt(1, 0), cell);
        @autoreleasepool
        {
            table->removeRow(1);
        }
        QVERIFY(!QAccessible::accessibleInterface(cellId));
    }

    void clearedTreeFilterDeletesCollapsedCells_data() const
    {
        QTest::addColumn<bool>("createNativeCells");
        // Native rows look up their outer cells to calculate their frames.
        // This creates cell interfaces without native elements.
        QTest::newRow("cells-without-native-elements") << false;
        // Changed model data replaces the native rows. The cache cleanup then drops
        // the native cells, while the workaround keeps the cell interfaces.
        if (hasNativeCacheCleanup())
            QTest::newRow("released-native-elements") << true;
    }

    void clearedTreeFilterDeletesCollapsedCells() const
    {
        if (!keepsCollapsedCells())
            QSKIP("This Qt version does not keep accessible cells of collapsed branches");

        QFETCH(bool, createNativeCells);

        const int columnCount = 3;
        const int folderCount = 3;
        QStandardItemModel model;
        auto *rootItem = new QStandardItem(QStringLiteral("root"));
        rootItem->setColumnCount(columnCount);
        for (int folder = 0; folder < folderCount; ++folder)
        {
            auto *folderItem = new QStandardItem(QStringLiteral("folder %1").arg(folder));
            folderItem->setColumnCount(columnCount);
            for (int file = 0; file < 3; ++file)
                folderItem->appendRow(new QStandardItem(QStringLiteral("file %1-%2").arg(folder).arg(file)));
            rootItem->appendRow(folderItem);
        }
        model.appendRow(rootItem);
        model.setColumnCount(columnCount);

        QSortFilterProxyModel proxy;
        proxy.setRecursiveFilteringEnabled(true);
        proxy.setSourceModel(&model);

        QTreeView view;
        QAccessibleInterface *iface = nullptr;
        id native = nil;
        @autoreleasepool
        {
            view.setModel(&proxy);
            view.resize(640, 480);
            view.show();
            QApplication::processEvents();
            QAccessible::setActive(true);
            iface = QAccessible::queryAccessibleInterface(&view);
            QVERIFY(iface);
            native = nativeElement(QAccessible::uniqueId(iface));
            QVERIFY(native);
        }

        for (int iteration = 0; iteration < 3; ++iteration)
        {
            id nativeFileCell = nil;
            @autoreleasepool
            {
                // The file must be in the first folder. Other folders move when the
                // filter is cleared, and Qt's child cache can then replace the hidden
                // file cells with folder cells, depending on the hash seed.
                proxy.setFilterFixedString(QStringLiteral("file 0-1"));
                view.expandAll();
                QApplication::processEvents();

                NSArray *rows = [native accessibilityRows];
                QCOMPARE(rows.count, 3UL);
                for (id row in rows)
                {
                    if (createNativeCells)
                    {
                        NSArray *cells = [row accessibilityChildren];
                        QCOMPARE(cells.count, static_cast<NSUInteger>(columnCount));
                        for (id cell in cells)
                            QVERIFY([cell accessibilityTitle]);
                    }
                    else
                    {
                        QVERIFY(!NSIsEmptyRect([row accessibilityFrame]));
                    }
                }
                if (createNativeCells)
                    nativeFileCell = [[rows[2] accessibilityChildren][0] retain];
            }

            QAccessibleInterface *fileCell = iface->tableInterface()->cellAt(2, 0);
            QVERIFY(fileCell);
            QCOMPARE(fileCell->text(QAccessible::Name), QStringLiteral("file 0-1"));
            const QAccessible::Id fileCellId = QAccessible::uniqueId(fileCell);
            if (createNativeCells)
            {
                @autoreleasepool
                {
                    rootItem->setData(iteration);
                }
                QVERIFY(![nativeFileCell accessibilityTitle]);
                [nativeFileCell release];
                QCOMPARE(QAccessible::accessibleInterface(fileCellId), fileCell);
            }

            @autoreleasepool
            {
                proxy.setFilterFixedString({});
                view.collapseAll();
                // The file still exists, but its collapsed folder hides it.
                QVERIFY(fileCell->isValid());
                QCOMPARE(fileCell->tableCellInterface()->rowIndex(), -1);
                // This resets the table and deletes its cached cells.
                view.expand(proxy.index(0, 0));
            }
            QVERIFY(!QAccessible::accessibleInterface(fileCellId));

            @autoreleasepool
            {
                NSArray *rows = [native accessibilityRows];
                QCOMPARE(rows.count, static_cast<NSUInteger>(1 + folderCount));
                NSArray *cells = [rows[folderCount] accessibilityChildren];
                QCOMPARE(QString::fromNSString([cells[0] accessibilityTitle]), QStringLiteral("folder 2"));
                QVERIFY([cells[0] accessibilityParent] == rows[folderCount]);
            }
        }
    }

    void collapsedCellHasNoNativeRow() const
    {
        if (!keepsCollapsedCells())
            QSKIP("This Qt version does not keep accessible cells of collapsed branches");

        QStandardItemModel model;
        auto *folderItem = new QStandardItem(QStringLiteral("folder"));
        folderItem->appendRow(new QStandardItem(QStringLiteral("file")));
        model.appendRow(folderItem);

        QTreeView view;
        @autoreleasepool
        {
            view.setModel(&model);
            view.expandAll();
            view.show();
            QApplication::processEvents();
            QAccessible::setActive(true);
            QAccessibleInterface *iface = QAccessible::queryAccessibleInterface(&view);
            QVERIFY(iface);
            QAccessibleInterface *fileCell = iface->tableInterface()->cellAt(1, 0);
            QVERIFY(fileCell);

            view.collapseAll();
            QCOMPARE(fileCell->tableCellInterface()->rowIndex(), -1);
            // The native element still represents the cell but has no parent row.
            id native = nativeElement(QAccessible::uniqueId(fileCell));
            QVERIFY(native);
            QCOMPARE(QString::fromNSString([native accessibilityTitle]), QStringLiteral("file"));
            QVERIFY(![native accessibilityParent]);
        }
    }
};

QTEST_MAIN(TestMacAccessibility)
#include "testmacaccessibility.moc"
