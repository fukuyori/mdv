// The tab implementation currently lives in main.cpp. Test that production
// code directly, with an isolated settings store and temporary documents.
#define main mdvApplicationMain
#include "../src/main.cpp"
#undef main

#include <QElapsedTimer>
#include <QEventLoop>
#include <QTemporaryDir>
#include <QThread>
#include <cstdlib>
#include <iostream>

namespace {

void require(bool condition, const char *message)
{
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}

template <typename Predicate>
void waitFor(Predicate predicate, const char *message)
{
    QElapsedTimer timer;
    timer.start();
    while (!predicate() && timer.elapsed() < 20000) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        QThread::msleep(5);
    }
    require(predicate(), message);
}

void settle(int milliseconds = 600)
{
    QEventLoop loop;
    QTimer::singleShot(milliseconds, &loop, &QEventLoop::quit);
    loop.exec();
}

QVariant runJs(QWebEnginePage *page, const QString &script)
{
    QVariant result;
    QEventLoop loop;
    bool completed = false;
    page->runJavaScript(script, [&](const QVariant &value) {
        result = value;
        completed = true;
        loop.quit();
    });
    QTimer::singleShot(10000, &loop, &QEventLoop::quit);
    loop.exec();
    require(completed, "JavaScript evaluation timed out");
    return result;
}

void replaceFile(const QString &path, const QString &text)
{
    QSaveFile file(path);
    require(file.open(QIODevice::WriteOnly), "could not write temporary document");
    const QByteArray bytes = text.toUtf8();
    require(file.write(bytes) == bytes.size(), "short document write");
    require(file.commit(), "could not replace temporary document");
}

} // namespace

int main(int argc, char **argv)
{
    QCoreApplication::setAttribute(Qt::AA_ShareOpenGLContexts);
    QApplication app(argc, argv);
    QTemporaryDir temporary;
    require(temporary.isValid(), "could not create temporary directory");
    QSettings::setDefaultFormat(QSettings::IniFormat);
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, temporary.path());
    QCoreApplication::setOrganizationName("mdv-reload-test");
    QCoreApplication::setApplicationName("mdv-reload-test");
    {
        QSettings settings;
        settings.setValue("alwaysReloadExternalChanges", true);
        settings.setValue("editorVisible", true);
        settings.setValue("language", "en");
    }

    QString text;
    for (int i = 0; i < 100; ++i) {
        text += QStringLiteral("## Section %1\n\nParagraph %1. Some text to read and select.\n\n").arg(i);
    }
    const QString path = temporary.filePath("reload.md");
    replaceFile(path, text);
    MainWindow window;
    window.openFileFromCommandLine(path);
    window.show();
    auto *tab = window.activeTab();
    require(tab != nullptr, "document tab was not opened");
    auto *editor = tab->editor();
    auto *page = tab->preview()->page();

    int dialogs = 0;
    QTimer dismissDialogs;
    QObject::connect(&dismissDialogs, &QTimer::timeout, [&] {
        for (auto *widget : QApplication::topLevelWidgets()) {
            if (auto *dialog = qobject_cast<QMessageBox *>(widget); dialog && dialog->isVisible()) {
                ++dialogs;
                dialog->done(QMessageBox::No);
            }
        }
    });
    dismissDialogs.start(20);

    waitFor([&] {
        return runJs(page, QStringLiteral(
            "typeof __mdvSetContent === 'function' && document.getElementById('content')"
            " && document.getElementById('content').innerText.includes('Section 99')")).toBool();
    }, "initial preview did not finish rendering");
    settle();

    QTextCursor cursor(editor->document());
    const int selectionStart = text.indexOf("Paragraph 40");
    cursor.setPosition(selectionStart);
    cursor.setPosition(selectionStart + 12, QTextCursor::KeepAnchor);
    editor->setTextCursor(cursor);
    editor->verticalScrollBar()->setValue(editor->verticalScrollBar()->maximum() / 2);
    settle();
    require(runJs(page, QStringLiteral("window.scrollY")).toInt() > 100,
        "preview did not scroll away from the top");
    const int oldVisibleBlock = editor->cursorForPosition(QPoint(2, 2)).blockNumber();
    const int oldVisiblePosition = editor->cursorForPosition(QPoint(2, 2)).position();
    const int oldPosition = editor->textCursor().position();
    const int oldAnchor = editor->textCursor().anchor();
    const int oldPreviewScroll = runJs(page, QStringLiteral("window.scrollY")).toInt();
    editor->copy();
    require(!tab->isModified(), "selection/copy marked the document modified");

    text += QStringLiteral("\nExternal append one.\n");
    replaceFile(path, text);
    waitFor([&] { return editor->toPlainText() == text; }, "external update was not reloaded");
    settle(); // Also cover the formerly queued 120 ms update.
    require(dialogs == 0, "unmodified automatic reload displayed a dialog");
    require(!tab->isModified(), "reload left the document marked modified");
    require(editor->textCursor().position() == oldPosition && editor->textCursor().anchor() == oldAnchor,
        "reload lost the editor cursor or selection");
    require(editor->cursorForPosition(QPoint(2, 2)).blockNumber() == oldVisibleBlock,
        "editor viewport does not match its restored scrollbar");
    require(editor->cursorForPosition(QPoint(2, 2)).position() == oldVisiblePosition,
        "reload lost the first visible wrapped line");
    require(std::abs(runJs(page, QStringLiteral("window.scrollY")).toInt() - oldPreviewScroll) <= 3,
        "reload lost the preview scroll position");

    window.setEditorPaneVisible(false, false);
    settle();
    runJs(page, QStringLiteral("window.scrollTo(0, 2400)"));
    settle();
    const int hiddenEditorPreviewScroll = runJs(page, QStringLiteral("window.scrollY")).toInt();
    require(hiddenEditorPreviewScroll > 100, "preview-only view did not scroll");
    text += QStringLiteral("\nExternal append two.\n");
    replaceFile(path, text);
    waitFor([&] { return editor->toPlainText() == text; }, "second update was not reloaded");
    settle();
    require(std::abs(runJs(page, QStringLiteral("window.scrollY")).toInt() - hiddenEditorPreviewScroll) <= 3,
        "preview-only reload lost the scroll position");

    text = QStringLiteral("# Short document\n");
    replaceFile(path, text);
    waitFor([&] { return editor->toPlainText() == text; }, "shortened document was not reloaded");
    settle();
    require(editor->textCursor().position() <= text.size(), "cursor was not clamped to shortened text");
    require(runJs(page, QStringLiteral("window.scrollY")).toInt() == 0,
        "shortened preview was not clamped to its scroll range");
    require(dialogs == 0 && !tab->isModified(), "automatic reload changed modified state or prompted");

    // Keeping the viewing position must not bypass protection for real edits.
    editor->insertPlainText(QStringLiteral("Local edit"));
    const QString edited = editor->toPlainText();
    require(tab->isModified(), "real edit was not marked modified");
    replaceFile(path, QStringLiteral("# External replacement\n"));
    waitFor([&] { return dialogs > 0; }, "real unsaved edit did not trigger confirmation");
    require(editor->toPlainText() == edited, "declined reload discarded local edits");

    std::cout << "document reload position preservation test passed\n";
    return EXIT_SUCCESS;
}
