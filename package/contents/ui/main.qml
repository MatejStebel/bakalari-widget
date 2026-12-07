import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import "../code/timetableParser.js" as TimetableParser
import "../code/themeParser.js" as ThemeParser


PlasmoidItem {
    id: root

    preferredRepresentation: fullRepresentation

    property string cycle: ""
    property var lessonTimes: []
    property var days: []

    property string loadError: ""

    property string sessionPassword: ""
    property string accessToken: ""
    property string apiStatus: ""
    property bool apiBusy: false
    property int weekOffset: 0
    property string credentialStatus: ""
    property int sessionGeneration: 0
    property var lastApiData: null
    property string teacherOverridesJson:
        plasmoid.configuration.teacherOverrides || "{}"
    property string themeJson:
        plasmoid.configuration.themeJson || ""
    property var themeData: ThemeParser.parseTheme(
        root.themeJson
    ).theme
    property bool logoutRequested:
        plasmoid.configuration.logoutRequested
    property bool loginRequested:
        plasmoid.configuration.loginRequested

    function themeColor(name) {
        var value = root.themeData[name] || "000000"
        return "#" + value
    }

    function themeNumber(name, fallback) {
        var value = Number(root.themeData[name])
        return isFinite(value) && value >= 0 ? value : fallback
    }

    onLogoutRequestedChanged: {
        if (!root.logoutRequested) {
            return
        }

        root.forgetPasswordAndLogout()

        // Reset the one-shot request.
        plasmoid.configuration.logoutRequested = false
    }

    onLoginRequestedChanged: {
        if (!root.loginRequested) {
            return
        }
        plasmoid.configuration.loginRequested = false
        root.tryAutomaticLogin()
    }

    onTeacherOverridesJsonChanged: {
        if (root.lastApiData !== null) {
            root.applyTimetableData(
                root.lastApiData
            )
        }
    }
    Loader {
        id: walletLoader
        source: "WalletDbus.qml"
        onLoaded: Qt.callLater(function() { root.tryAutomaticLogin() })
        onStatusChanged: {
            if (status === Loader.Error) {
                root.credentialStatus = i18n("Password storage is unavailable. You can still log in for this session.")
            }
        }
    }
    function normalizedServerUrl() {
        var url = plasmoid.configuration.serverUrl.trim()

        while (url.endsWith("/")) {
            url = url.slice(0, -1)
        }

        return url
    }
    function walletKey() {
        var server =
            root.normalizedServerUrl()

        var username =
            plasmoid.configuration.username.trim()

        if (
            server === ""
            || username === ""
        ) {
            return ""
        }

        return server + "|" + username
    }


    function savePasswordToWallet(key, password, generation) {
        if (key === "" || password === "") {
            return
        }
        if (!walletLoader.item) {
            root.credentialStatus = i18n("Logged in, but the password could not be saved.")
            return
        }
        walletLoader.item.savePassword(key, password, function(error) {
            if (generation !== root.sessionGeneration) { return }
            root.credentialStatus = error
                ? i18n("Logged in, but the password could not be saved to KWallet.") : ""
        })
    }
    function forgetPasswordAndLogout() {
        var key = root.walletKey()
        root.clearLoginSession()
        var generation = root.sessionGeneration
        if (key !== "") {
            if (!walletLoader.item) {
                root.credentialStatus = i18n("Logged out, but the saved password could not be removed.")
                return
            }
            walletLoader.item.deletePassword(key, function(error) {
                if (generation !== root.sessionGeneration) { return }
                root.credentialStatus = error
                    ? i18n("Logged out, but the saved password could not be removed from KWallet.") : ""
            })
        }
    }

    function clearLoginSession() {
        ++root.sessionGeneration
        refreshTimer.stop()

        root.accessToken = ""
        root.sessionPassword = ""
        root.lastApiData = null

        root.cycle = ""
        root.lessonTimes = []
        root.days = []

        root.apiBusy = false
        root.apiStatus = "Logged out"
        root.credentialStatus = ""
    }

    function tryAutomaticLogin() {
        var key = root.walletKey()

        if (key === "" || !walletLoader.item || root.accessToken !== ""
                || root.apiBusy || root.sessionPassword !== "") {
            return
        }
        var generation = root.sessionGeneration
        walletLoader.item.loadPassword(key, function(error, password) {
            if (generation !== root.sessionGeneration || key !== root.walletKey()
                    || root.apiBusy || root.sessionPassword !== "" || root.accessToken !== "") {
                return
            }
            if (error) {
                root.credentialStatus = i18n("Could not read KWallet. Enter your password to log in.")
                return
            }
            root.credentialStatus = ""
            if (password) {
                root.sessionPassword = password
                root.loginToBakalari()
            }
        })
    }
    function loadTeacherOverrides() {
        try {
            var overrides = JSON.parse(
                plasmoid.configuration.teacherOverrides
                || "{}"
            )

            if (
                overrides === null
                || Array.isArray(overrides)
                || typeof overrides !== "object"
            ) {
                return {}
            }

            return overrides

        } catch (error) {
            console.error(
                "Invalid teacher overrides:",
                error
            )

            return {}
        }
    }
    Timer {
        id: refreshTimer

        interval:
            Math.max(
                1,
                plasmoid.configuration.refreshInterval
            )
            * 60
            * 1000

        repeat: true
        running:
            root.accessToken !== ""

        onTriggered: {
            root.fetchTimetable()
        }
    }
    Connections {
        target:
            plasmoid.configuration

        function onRefreshIntervalChanged() {
            refreshTimer.restart()
        }
        function onServerUrlChanged() {
            root.clearLoginSession()
            root.tryAutomaticLogin()
        }
        function onUsernameChanged() {
            root.clearLoginSession()
            root.tryAutomaticLogin()
        }
        function onThemeJsonChanged() {
            root.themeData = ThemeParser.parseTheme(
                plasmoid.configuration.themeJson
            ).theme
        }
    }


    function applyTimetableData(data) {
        root.lastApiData = data

        // Save a lightweight teacher list
        // for the settings page.
        var teachers =
            TimetableParser.buildTeacherList(
                data.Teachers || []
            )

        var teacherJson =
            JSON.stringify(teachers)

        if (
            plasmoid.configuration.teacherList
            !== teacherJson
        ) {
            plasmoid.configuration.teacherList =
                teacherJson
        }

        var parsed =
            TimetableParser.parseTimetable(
                data,
                root.loadTeacherOverrides()
            )

        root.cycle =
            parsed.cycle

        root.lessonTimes =
            parsed.hours

        root.days =
            parsed.days
    }

    property date currentTime: new Date()

    Timer {
        interval: 30000
        repeat: true
        running: true

        onTriggered: {
            root.currentTime = new Date()
        }
    }
    function isCurrentHour(hour) {
        if (
            root.weekOffset !== 0
            || !hour
            || !hour.start
            || !hour.end
        ) {
            return false
        }

        var now = root.currentTime

        var startParts =
            hour.start.split(":")

        var endParts =
            hour.end.split(":")

        if (
            startParts.length < 2
            || endParts.length < 2
        ) {
            return false
        }

        var nowMinutes =
            now.getHours() * 60
            + now.getMinutes()

        var startMinutes =
            parseInt(startParts[0]) * 60
            + parseInt(startParts[1])

        var endMinutes =
            parseInt(endParts[0]) * 60
            + parseInt(endParts[1])

        return (
            nowMinutes >= startMinutes
            && nowMinutes < endMinutes
        )
    }

    function selectedWeekDate() {
        var date = new Date(
            root.currentTime.getTime()
        )

        date.setHours(12, 0, 0, 0)
        date.setDate(
            date.getDate() + root.weekOffset * 7
        )

        return date
    }

    function weekNumber(date) {
        var thursday = new Date(Date.UTC(
            date.getFullYear(),
            date.getMonth(),
            date.getDate()
        ))

        var day = thursday.getUTCDay() || 7

        thursday.setUTCDate(
            thursday.getUTCDate() + 4 - day
        )

        var yearStart = new Date(Date.UTC(
            thursday.getUTCFullYear(),
            0,
            1
        ))

        return Math.ceil(
            ((thursday - yearStart) / 86400000 + 1) / 7
        )
    }

    function selectedWeekDateRange() {
        var monday = root.selectedWeekDate()

        monday.setDate(
            monday.getDate()
            - (monday.getDay() + 6) % 7
        )

        var sunday = new Date(monday.getTime())
        sunday.setDate(
            sunday.getDate() + 6
        )

        function formatDate(date) {
            return String(date.getDate()).padStart(2, "0")
                + "."
                + String(date.getMonth() + 1).padStart(2, "0")
                + "."
                + date.getFullYear()
        }

        return formatDate(monday)
            + " - "
            + formatDate(sunday)
    }

    function changeWeek(offset) {
        root.weekOffset += offset

        if (root.accessToken !== "") {
            root.fetchTimetable()
        }
    }

    function isToday(day) {
        if (!day) {
            return false
        }

        var now = root.currentTime

        var year =
            now.getFullYear()

        var month =
            String(now.getMonth() + 1)
            .padStart(2, "0")

        var date =
            String(now.getDate())
            .padStart(2, "0")

        var today =
            year
            + "-"
            + month
            + "-"
            + date

        var dayDate =
            String(day.date || "")

        // Works for both:
        // 2026-10-05
        // 2026-10-05T00:00:00+02:00
        if (
            dayDate.substring(0, 10)
            === today
        ) {
            return true
        }

        return false
    }
    
    function loginToBakalari() {
        if (root.apiBusy) { return }
        var server = normalizedServerUrl()
        var username = plasmoid.configuration.username.trim()

        if (server === "") {
            apiStatus = "Server URL is missing"
            return
        }

        if (username === "") {
            apiStatus = "Username is missing"
            return
        }

        if (sessionPassword === "") {
            apiStatus = "Password is missing"
            return
        }

        apiBusy = true
        apiStatus = "Logging in..."
        var generation = ++root.sessionGeneration
        var key = root.walletKey()
        var password = root.sessionPassword

        var request = new XMLHttpRequest()

        request.open(
            "POST",
            server + "/api/login"
        )

        request.setRequestHeader(
            "Content-Type",
            "application/x-www-form-urlencoded"
        )

        request.onreadystatechange = function() {
            if (
                request.readyState
                !== XMLHttpRequest.DONE
            ) {
                return
            }

            if (generation !== root.sessionGeneration || key !== root.walletKey()) {
                password = ""
                return
            }

            root.apiBusy = false

            if (request.status !== 200) {
                password = ""
                root.apiStatus =
                    "Login failed (HTTP "
                    + request.status
                    + ")"

                return
            }

            var response

            try {
                response = JSON.parse(
                    request.responseText
                )
            } catch (error) {
                password = ""
                root.apiStatus =
                    "Invalid login response"

                console.error(
                    "Could not parse login response:",
                    error
                )

                return
            }

            if (
                !response.access_token
                || response.access_token === ""
            ) {
                password = ""
                root.apiStatus =
                    "Login response has no access token"

                return
            }

            root.accessToken =
            response.access_token

            root.apiStatus =
                "Logged in"

            // Save it BEFORE clearing sessionPassword.
            root.savePasswordToWallet(
                key, password, generation
            )
            password = ""

            refreshTimer.restart()

            root.sessionPassword = ""

            root.fetchTimetable()
        }
        var body =
            "client_id=ANDR"
            + "&grant_type=password"
            + "&username="
            + encodeURIComponent(username)
            + "&password="
            + encodeURIComponent(password)

        request.send(body)
    }
    function todayForApi() {
        var date = root.selectedWeekDate()

        var year = date.getFullYear()

        var month =
            String(date.getMonth() + 1)
            .padStart(2, "0")

        var day =
            String(date.getDate())
            .padStart(2, "0")

        return year + "-" + month + "-" + day
    }


    function fetchTimetable() {
        console.log("fetchTimetable called")
        if (root.accessToken === "") {
            root.apiStatus = "Not logged in"
            return
        }

        root.apiBusy = true
        root.apiStatus = "Loading timetable..."

        var request = new XMLHttpRequest()
        var generation = root.sessionGeneration
        var key = root.walletKey()

        var url =
            root.normalizedServerUrl()
            + "/api/3/timetable/actual?date="
            + root.todayForApi()

        request.open(
            "GET",
            url
        )

        request.setRequestHeader(
            "Authorization",
            "Bearer " + root.accessToken
        )

        request.onreadystatechange = function() {
            if (
                request.readyState
                !== XMLHttpRequest.DONE
            ) {
                return
            }

            if (generation !== root.sessionGeneration || key !== root.walletKey()) {
                return
            }

            root.apiBusy = false

            if (request.status !== 200) {
                root.apiStatus =
                    "Timetable failed (HTTP "
                    + request.status
                    + ")"

                return
            }

            try {
                var data = JSON.parse(
                    request.responseText
                )

                root.applyTimetableData(data)

            } catch (error) {
                root.apiStatus =
                    "Could not process timetable"

                console.error(
                    "Timetable processing error:",
                    error
                )

                return
            }

            root.apiStatus =
                "Timetable updated at "
                + Qt.formatTime(
                    new Date(),
                    "HH:mm"
                )
        }

        request.send()
    }

    function lessonForHour(day, hourId) {
        if (!day || !day.lessons) {
            return null
        }

        for (
            var i = 0;
            i < day.lessons.length;
            i++
        ) {
            var lesson = day.lessons[i]

            if (
                String(lesson.hourId)
                === String(hourId)
            ) {
                return lesson
            }
        }

        return null
    }


    function dayName(dayNumber) {
        switch (Number(dayNumber)) {
        case 1:
            return "Monday"

        case 2:
            return "Tuesday"

        case 3:
            return "Wednesday"

        case 4:
            return "Thursday"

        case 5:
            return "Friday"

        case 6:
            return "Saturday"

        case 7:
            return "Sunday"

        default:
            return ""
        }
    }


    fullRepresentation: Item {
        id: representation

        implicitWidth: 900
        implicitHeight: 500

        Layout.minimumWidth: 360

        property int dayWidth: Math.max(
            42,
            Math.min(96, availableWidth * 0.12)
        )
        property int lessonWidth: Math.max(
            42,
            (availableWidth - dayWidth
                - root.lessonTimes.length * cellSpacing)
                / Math.max(1, root.lessonTimes.length)
        )
        property int headerHeight: Math.max(
            34,
            Math.min(64, availableHeight * 0.13)
        )
        property int lessonHeight: Math.max(
            42,
            (availableHeight - statusHeight - headerHeight
                - Math.max(0, root.days.length - 1) * cellSpacing)
                / Math.max(1, root.days.length)
        )
        property int statusHeight: root.accessToken !== ""
            ? headerHeight + (root.credentialStatus !== ""
                ? secondaryFontSize + outerPadding * 2
                : 0)
            : secondaryFontSize * 2 + outerPadding * 2
        property int availableWidth: Math.max(
            1,
            width - outerPadding * 2
        )
        property int availableHeight: Math.max(
            1,
            height - outerPadding * 2
        )
        property real uiScale: Math.max(
            0.75,
            Math.min(
                1.35,
                Math.min(
                    Math.max(1, width) / 900,
                    Math.max(1, height) / 500
                )
            )
        )
        property int outerPadding: Math.max(
            6,
            Math.round(themeNumber("dpPaddingLeft", 3) * uiScale + 3)
        )
        property int cellSpacing: Math.max(
            4,
            Math.round(themeNumber("dpDividerWidth", 1) * 2 + 3 * uiScale)
        )
        property int primaryFontSize: Math.max(
            11,
            Math.round(themeNumber("spPrimaryText", 18) * uiScale)
        )
        property int secondaryFontSize: Math.max(
            9,
            Math.round(themeNumber("spSecondaryText", 12) * uiScale)
        )
        property int infoFontSize: Math.max(
            8,
            Math.round(themeNumber("spInfolineTextSize", 12) * uiScale)
        )
        property bool compact: width < 520
        property color accentColor: root.themeColor("cHighlight")
        property color surfaceColor: root.themeColor("cHeaderBg")
        property color alternateSurfaceColor: root.themeColor("cABg")
        property color secondaryTextColor: root.themeColor("cASecondaryText")

        property color accentSurface: root.themeColor("cHBg")


        Item {
            id: timetableScroll

            anchors.fill: parent

            clip: true


            Item {
                id: timetable

                width: Math.max(
                    1,
                    timetableScroll.width
                )

                height: Math.max(1, timetableScroll.height)

                ColumnLayout {
                    id: timetableColumn
                    anchors.fill: parent
                    anchors.margins: representation.outerPadding

                    spacing:
                        representation.cellSpacing

                    RowLayout {
                        Layout.fillWidth: true

                        visible:
                            root.accessToken !== ""

                        Layout.preferredHeight:
                            representation.headerHeight

                        ToolButton {
                            icon.name: "go-previous"
                            display: AbstractButton.IconOnly
                            enabled: !root.apiBusy
                            onClicked: root.changeWeek(-1)

                            ToolTip.visible: hovered
                            ToolTip.text: i18n("Previous week")
                        }

                        PlasmaComponents.Label {
                            Layout.fillWidth: true

                            text: root.selectedWeekDateRange()

                            horizontalAlignment:
                                Text.AlignHCenter

                            verticalAlignment:
                                Text.AlignVCenter

                            font.bold: true
                            font.pixelSize:
                                representation.secondaryFontSize
                        }

                        ToolButton {
                            icon.name: "go-next"
                            display: AbstractButton.IconOnly
                            enabled: !root.apiBusy
                            onClicked: root.changeWeek(1)

                            ToolTip.visible: hovered
                            ToolTip.text: i18n("Next week")
                        }

                        ToolButton {
                            icon.name: "view-refresh"
                            display: AbstractButton.IconOnly
                            enabled: !root.apiBusy
                            onClicked: root.fetchTimetable()

                            ToolTip.visible: hovered
                            ToolTip.text: i18n("Refresh timetable")
                        }
                    }
                    PlasmaComponents.Label {
                        Layout.fillWidth: true

                        visible: root.credentialStatus !== ""
                        text: root.credentialStatus
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                    }

                    PlasmaComponents.Label {
                        Layout.fillWidth: true

                        visible:
                            root.apiStatus !== "" && root.accessToken === ""

                        text:
                            root.apiStatus

                        horizontalAlignment:
                            Text.AlignHCenter

                        opacity: 0.8
                    }

                    PlasmaComponents.Label {
                        Layout.fillWidth: true

                        visible:
                            root.accessToken === ""

                        text:
                            i18n("You are not logged in. Open widget settings to add your password.")

                        horizontalAlignment:
                            Text.AlignHCenter

                        opacity: 0.8
                    }
                    // -------------------------
                    // Hour header
                    // -------------------------

                    RowLayout {
                        Layout.fillWidth: true

                        Layout.preferredHeight:
                            representation.headerHeight

                        visible: root.accessToken !== ""

                        spacing:
                            representation.cellSpacing


                        // Top-left corner
                        PlasmaComponents.Label {
                            Layout.minimumWidth:
                                representation.dayWidth

                            Layout.preferredWidth:
                                representation.dayWidth

                            Layout.fillHeight: true

                            text:
                                root.cycle

                            horizontalAlignment:
                                Text.AlignHCenter

                            verticalAlignment:
                                Text.AlignVCenter

                            font.bold: true
                            font.pixelSize: representation.secondaryFontSize
                            color: root.themeColor("cHeaderSecondaryText")
                        }


                        Repeater {
                            model:
                                root.lessonTimes

                            delegate: Rectangle {
                                required property var modelData

                                Layout.fillWidth: true

                                Layout.minimumWidth:
                                    representation.lessonWidth

                                Layout.preferredWidth:
                                    representation.lessonWidth

                                Layout.fillHeight: true

                                radius: 6

                                color:
                                    root.isCurrentHour(modelData)
                                            ? representation.accentSurface
                                            : representation.alternateSurfaceColor

                                        border.width: 1
                                        border.color:
                                            root.isCurrentHour(modelData)
                                            ? representation.accentColor
                                            : "transparent"

                                ColumnLayout {
                                    anchors.fill: parent

                                    anchors.margins: representation.outerPadding / 2

                                    spacing: 0


                                    PlasmaComponents.Label {
                                        Layout.fillWidth: true

                                        text:
                                            modelData.number

                                        horizontalAlignment:
                                            Text.AlignHCenter

                                        verticalAlignment:
                                            Text.AlignVCenter

                                        font.bold: true
                                        font.pixelSize: representation.primaryFontSize
                                        color: root.themeColor("cHeaderPrimaryText")
                                    }


                                    PlasmaComponents.Label {
                                        Layout.fillWidth: true

                                        text:
                                            modelData.start
                                            + "–"
                                            + modelData.end

                                        horizontalAlignment:
                                            Text.AlignHCenter

                                        verticalAlignment:
                                            Text.AlignVCenter

                                        font.pixelSize: representation.secondaryFontSize
                                        color:
                                            representation.secondaryTextColor
                                    }
                                }
                            }
                        }
                    }

                    // -------------------------
                    // Days
                    // -------------------------

                    Repeater {
                        model: root.days
                        visible: root.accessToken !== ""

                        delegate: RowLayout {
                            id: dayRow

                            required property var modelData

                            property var dayData:
                                modelData

                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Layout.minimumHeight:
                                representation.lessonHeight

                            Layout.preferredHeight:
                                representation.lessonHeight

                            spacing:
                                representation.cellSpacing


                            Rectangle {
                                Layout.minimumWidth:
                                    representation.dayWidth

                                Layout.preferredWidth:
                                    representation.dayWidth

                                Layout.fillHeight: true

                                radius: 6

                                color:
                                    root.isToday(dayRow.dayData)
                                    ? representation.accentSurface
                                    : representation.alternateSurfaceColor

                                border.width:
                                    root.isToday(dayRow.dayData) ? 1 : 0
                                border.color:
                                    representation.accentColor

                                PlasmaComponents.Label {
                                    anchors.fill: parent

                                    text:
                                        root.dayName(
                                            dayRow.dayData.dayOfWeek
                                        )

                                    horizontalAlignment:
                                        Text.AlignHCenter

                                    verticalAlignment:
                                        Text.AlignVCenter

                                    font.bold: true
                                    font.pixelSize: representation.secondaryFontSize
                                    color: root.themeColor("cHPrimaryText")
                                }
                            }

                            Rectangle {
                                visible:
                                dayRow.dayData.allDayEvent === true

                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                Layout.minimumHeight:
                                representation.lessonHeight

                                radius: 6

                                color: root.themeColor("cABg")

                                border.width: 1

                                border.color: root.themeColor("cDivider")

                                PlasmaComponents.Label {
                                    anchors.fill: parent
                                    anchors.margins: representation.outerPadding

                                    text:
                                    dayRow.dayData.eventText || ""

                                    horizontalAlignment:
                                    Text.AlignHCenter

                                    verticalAlignment:
                                    Text.AlignVCenter

                                    wrapMode:
                                    Text.WordWrap

                                    font.bold: true
                                    font.pixelSize: representation.secondaryFontSize
                                    color: root.themeColor("cAPrimaryText")
                                }
                            }

                            // One cell for every displayed
                            // school hour.
                            Repeater {
                                model:
                                dayRow.dayData.allDayEvent
                                ? []
                                : root.lessonTimes

                                delegate: Rectangle {
                                    required property var modelData

                                    property var lesson:
                                        root.lessonForHour(
                                            dayRow.dayData,
                                            modelData.id
                                        )
                                    property bool currentDay:
                                        root.isToday(dayRow.dayData)
                                    property bool currentHour:
                                        root.isCurrentHour(modelData)

                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    Layout.minimumWidth:
                                        representation.lessonWidth

                                    Layout.preferredWidth:
                                        representation.lessonWidth

                                    Layout.minimumHeight:
                                        representation.lessonHeight

                                    radius: 6

                                    color: {
                                        var baseColor

                                        if (!lesson) {
                                            baseColor = root.themeColor("cEmptyBg")
                                        } else if (lesson.status === "cancelled") {
                                            baseColor = root.themeColor("cError")
                                        } else if (lesson.status === "changed") {
                                            baseColor = root.themeColor("cChngBg")
                                        } else {
                                            baseColor = root.themeColor("cABg")
                                        }

                                        if (currentDay || currentHour) {
                                            var opacity = currentDay && currentHour
                                                ? 0.28
                                                : (currentHour ? 0.18 : 0.1)

                                            return Qt.tint(
                                                baseColor,
                                                Qt.rgba(
                                                    representation.accentColor.r,
                                                    representation.accentColor.g,
                                                    representation.accentColor.b,
                                                    opacity
                                                )
                                            )
                                        }

                                        return baseColor
                                    }

                                    border.width:
                                        lesson || currentDay || currentHour ? 1 : 0

                                    border.color:
                                        currentHour || currentDay
                                        ? representation.accentColor
                                        : (lesson
                                            ? root.themeColor("cDivider")
                                            : root.themeColor("cEmptyBg"))


                                    ColumnLayout {
                                        anchors.centerIn:
                                            parent

                                        width:
                                            parent.width - representation.outerPadding * 2

                                        spacing: 2


                                        PlasmaComponents.Label {
                                            Layout.fillWidth: true

                                            visible:
                                                lesson !== null

                                            text:
                                                lesson
                                                ? lesson.subject
                                                : ""

                                            horizontalAlignment:
                                                Text.AlignHCenter

                                            font.bold: true
                                            font.pixelSize: representation.primaryFontSize
                                            color: lesson && lesson.status === "changed"
                                                ? root.themeColor("cChngPrimaryText")
                                                : root.themeColor("cAPrimaryText")
                                            elide: Text.ElideRight
                                        }


                                        PlasmaComponents.Label {
                                            Layout.fillWidth: true

                                            visible:
                                                lesson !== null

                                            text:
                                                lesson
                                                ? lesson.teacher
                                                : ""

                                            horizontalAlignment:
                                                Text.AlignHCenter

                                            font.pixelSize: representation.secondaryFontSize
                                            color: lesson && lesson.status === "changed"
                                                ? root.themeColor("cChngSecondaryText")
                                                : root.themeColor("cASecondaryText")
                                            elide: Text.ElideRight
                                        }


                                        PlasmaComponents.Label {
                                            Layout.fillWidth: true

                                            visible:
                                                lesson !== null

                                            text:
                                                lesson
                                                ? lesson.room
                                                : ""

                                            horizontalAlignment:
                                                Text.AlignHCenter

                                            font.pixelSize: representation.secondaryFontSize
                                            color: root.themeColor("cARoomText")
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
