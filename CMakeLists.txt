cmake_minimum_required(VERSION 3.16)

project(mdv VERSION 0.7.2 LANGUAGES C CXX)

include(CTest)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)

if(WIN32)
    enable_language(RC)
endif()

set(MDV_MIN_QT_VERSION 6.10.3)
find_package(Qt6 ${MDV_MIN_QT_VERSION} REQUIRED
    COMPONENTS Widgets WebEngineWidgets WebChannel Network)

# CI builds enable AddressSanitizer and UndefinedBehaviorSanitizer for the
# whole tree (application, tests, and the vendored parser) to catch memory
# errors in the Markdown pipeline that a Release build would hide.
option(MDV_SANITIZE "Build with AddressSanitizer and UndefinedBehaviorSanitizer" OFF)
if(MDV_SANITIZE AND CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
    add_compile_options(-fsanitize=address,undefined -fno-omit-frame-pointer)
    add_link_options(-fsanitize=address,undefined)
endif()

add_library(md4c STATIC
    third_party/md4c/md4c.c
    third_party/md4c/md4c-html.c
    third_party/md4c/entity.c
)
target_include_directories(md4c PUBLIC third_party/md4c)

if(APPLE)
    add_executable(mdv MACOSX_BUNDLE
        src/antigravity_log.cpp
        src/claude_log.cpp
        src/codex_log.cpp
        src/main.cpp
        src/preview_interceptor.cpp
        src/preview_markdown.cpp
        src/preview_policy.cpp
        src/translation_validation.cpp
        resources/mdv.qrc
        resources/macos/mdv.icns
    )
    set_source_files_properties(resources/macos/mdv.icns PROPERTIES
        MACOSX_PACKAGE_LOCATION "Resources"
    )
elseif(WIN32)
    add_executable(mdv
        src/antigravity_log.cpp
        src/claude_log.cpp
        src/codex_log.cpp
        src/main.cpp
        src/preview_interceptor.cpp
        src/preview_markdown.cpp
        src/preview_policy.cpp
        src/translation_validation.cpp
        resources/mdv.qrc
        resources/windows/mdv.rc
    )
else()
    add_executable(mdv
        src/antigravity_log.cpp
        src/claude_log.cpp
        src/codex_log.cpp
        src/main.cpp
        src/preview_interceptor.cpp
        src/preview_markdown.cpp
        src/preview_policy.cpp
        src/translation_validation.cpp
        resources/mdv.qrc
    )
endif()

target_link_libraries(mdv PRIVATE
    Qt6::Widgets
    Qt6::WebEngineWidgets
    Qt6::WebChannel
    Qt6::Network
    md4c
)
target_compile_definitions(mdv PRIVATE MDV_VERSION="${PROJECT_VERSION}")

if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
    target_compile_options(mdv PRIVATE
        -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion
        -fstack-protector-strong
    )
    target_compile_options(md4c PRIVATE -fstack-protector-strong)
    target_compile_definitions(mdv PRIVATE
        $<$<CONFIG:Release>:_FORTIFY_SOURCE=3>
    )
    target_compile_definitions(md4c PRIVATE
        $<$<CONFIG:Release>:_FORTIFY_SOURCE=3>
    )
    if(UNIX AND NOT APPLE)
        target_link_options(mdv PRIVATE -Wl,-z,relro -Wl,-z,now)
    endif()
endif()

set_target_properties(mdv PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/resources/macos/Info.plist.in"
    MACOSX_BUNDLE_GUI_IDENTIFIER "com.fukuyori.mdv"
    MACOSX_BUNDLE_BUNDLE_NAME "mdv"
    MACOSX_BUNDLE_BUNDLE_VERSION "${PROJECT_VERSION}"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
    MACOSX_BUNDLE_ICON_FILE "mdv.icns"
)

if(WIN32)
    set_target_properties(mdv PROPERTIES WIN32_EXECUTABLE ON)
endif()

qt_finalize_executable(mdv)

if(BUILD_TESTING)
    add_executable(mdv_security_test tests/security_test.cpp)
    target_link_libraries(mdv_security_test PRIVATE md4c)
    add_test(NAME mdv_security_test COMMAND mdv_security_test)

    add_executable(mdv_codex_log_test
        tests/codex_log_test.cpp
        src/codex_log.cpp
    )
    target_include_directories(mdv_codex_log_test PRIVATE src)
    target_link_libraries(mdv_codex_log_test PRIVATE Qt6::Core)
    add_test(NAME mdv_codex_log_test COMMAND mdv_codex_log_test)

    add_executable(mdv_claude_log_test
        tests/claude_log_test.cpp
        src/claude_log.cpp
    )
    target_include_directories(mdv_claude_log_test PRIVATE src)
    target_link_libraries(mdv_claude_log_test PRIVATE Qt6::Core)
    add_test(NAME mdv_claude_log_test COMMAND mdv_claude_log_test)

    add_executable(mdv_antigravity_log_test
        tests/antigravity_log_test.cpp
        src/antigravity_log.cpp
    )
    target_include_directories(mdv_antigravity_log_test PRIVATE src)
    target_link_libraries(mdv_antigravity_log_test PRIVATE Qt6::Core)
    add_test(NAME mdv_antigravity_log_test COMMAND mdv_antigravity_log_test)

    add_executable(mdv_preview_markdown_test
        tests/preview_markdown_test.cpp
        src/preview_markdown.cpp
    )
    target_include_directories(mdv_preview_markdown_test PRIVATE src)
    target_link_libraries(mdv_preview_markdown_test PRIVATE Qt6::Core)
    add_test(NAME mdv_preview_markdown_test COMMAND mdv_preview_markdown_test)

    add_executable(mdv_preview_policy_test
        tests/preview_policy_test.cpp
        src/preview_policy.cpp
    )
    target_include_directories(mdv_preview_policy_test PRIVATE src)
    target_link_libraries(mdv_preview_policy_test PRIVATE Qt6::Core)
    add_test(NAME mdv_preview_policy_test COMMAND mdv_preview_policy_test)

    add_executable(mdv_preview_scroll_test tests/preview_scroll_test.cpp)
    target_include_directories(mdv_preview_scroll_test PRIVATE src)
    target_link_libraries(mdv_preview_scroll_test PRIVATE Qt6::WebEngineWidgets)
    add_test(NAME mdv_preview_scroll_test COMMAND mdv_preview_scroll_test)

    # Exercise real tabs and file-watcher reloads, including the delayed
    # preview update path. The test includes main.cpp with its entry renamed
    # and uses the application's generated meta-object definitions.
    get_target_property(MDV_RELOAD_TEST_SOURCES mdv SOURCES)
    list(FILTER MDV_RELOAD_TEST_SOURCES INCLUDE REGEX "\\.(cpp|qrc)$")
    list(FILTER MDV_RELOAD_TEST_SOURCES EXCLUDE REGEX "(^|/)main\\.cpp$")
    add_executable(mdv_document_reload_test
        tests/document_reload_test.cpp
        ${MDV_RELOAD_TEST_SOURCES}
    )
    set_target_properties(mdv_document_reload_test PROPERTIES AUTOMOC OFF)
    set_property(SOURCE tests/document_reload_test.cpp APPEND PROPERTY
        OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/main.cpp")
    add_dependencies(mdv_document_reload_test mdv_autogen)
    target_include_directories(mdv_document_reload_test PRIVATE src third_party/md4c
        "${CMAKE_CURRENT_BINARY_DIR}/mdv_autogen/include"
        "${CMAKE_CURRENT_BINARY_DIR}/mdv_autogen/include_$<CONFIG>")
    target_link_libraries(mdv_document_reload_test PRIVATE
        Qt6::Widgets Qt6::WebEngineWidgets Qt6::WebChannel Qt6::Network md4c)
    target_compile_definitions(mdv_document_reload_test PRIVATE MDV_VERSION="${PROJECT_VERSION}")
    add_test(NAME mdv_document_reload_test COMMAND mdv_document_reload_test)

    add_executable(mdv_translation_validation_test
        tests/translation_validation_test.cpp
        src/translation_validation.cpp
    )
    target_include_directories(mdv_translation_validation_test PRIVATE src)
    target_link_libraries(mdv_translation_validation_test PRIVATE Qt6::Core)
    add_test(NAME mdv_translation_validation_test COMMAND mdv_translation_validation_test)

    # Loads a hostile document into a real (offscreen) WebEngine page with
    # the production CSP and request interceptor, and checks that no script
    # runs, no file outside the document directory is read, and no network
    # request leaves the page.
    add_executable(mdv_preview_webengine_test
        tests/preview_webengine_test.cpp
        src/preview_interceptor.cpp
        src/preview_policy.cpp
    )
    target_include_directories(mdv_preview_webengine_test PRIVATE src)
    target_link_libraries(mdv_preview_webengine_test PRIVATE Qt6::WebEngineWidgets Qt6::WebEngineCore Qt6::Network)
    add_test(NAME mdv_preview_webengine_test COMMAND mdv_preview_webengine_test)
    # Chromium flags for the headless WebEngine test. Locked-down CI runners
    # (no user namespaces) additionally need --no-sandbox.
    set(MDV_WEBENGINE_TEST_CHROMIUM_FLAGS "--disable-gpu" CACHE STRING
        "QTWEBENGINE_CHROMIUM_FLAGS used when running mdv_preview_webengine_test")
    set_tests_properties(mdv_preview_webengine_test PROPERTIES
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QTWEBENGINE_CHROMIUM_FLAGS=${MDV_WEBENGINE_TEST_CHROMIUM_FLAGS}"
        TIMEOUT 120
    )
    set_tests_properties(mdv_preview_scroll_test mdv_document_reload_test PROPERTIES
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QTWEBENGINE_CHROMIUM_FLAGS=${MDV_WEBENGINE_TEST_CHROMIUM_FLAGS}"
        TIMEOUT 120
    )
endif()
