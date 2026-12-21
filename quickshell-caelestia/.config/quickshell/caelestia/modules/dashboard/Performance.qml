import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Scheme
import Caelestia.Services
import qs.components
import qs.services
import qs.modules.dashboard.performance

Item {
    id: root

    implicitWidth: placeholder.active ? Tokens.sizes.dashboard.perfPlaceholderWidth : content.implicitWidth
    implicitHeight: placeholder.active ? placeholder.implicitHeight + Tokens.padding.extraLarge * 2 : content.implicitHeight

    Loader {
        id: placeholder

        anchors.centerIn: parent
        active: !Config.dashboard.performance.showCpu && !(Config.dashboard.performance.showGpu && (IntelGpu.available || Gpu.type !== GpuType.None)) && !Npu.available && !Config.dashboard.performance.showMemory && !Config.dashboard.performance.showStorage && !Config.dashboard.performance.showNetwork && !(UPower.displayDevice.isLaptopBattery && Config.dashboard.performance.showBattery)
        asynchronous: true

        sourceComponent: ColumnLayout {
            spacing: Tokens.spacing.medium

            MaterialIcon {
                Layout.alignment: Qt.AlignHCenter
                text: "tune"
                fontStyle: Tokens.font.icon.builders.extraLarge.scale(2).build()
                color: Colours.palette.onSurfaceVariant
            }

            StyledText {
                Layout.topMargin: -Tokens.spacing.small
                Layout.alignment: Qt.AlignHCenter
                text: Tr.tr("No widgets enabled")
                font: Tokens.font.title.large
                color: Colours.palette.onSurface
            }

            StyledText {
                Layout.alignment: Qt.AlignHCenter
                text: Tr.tr("Enable widgets in the dashboard settings")
                font: Tokens.font.body.small
                color: Colours.palette.onSurfaceVariant
            }
        }
    }

    ColumnLayout {
        id: content

        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Tokens.spacing.medium
        visible: !placeholder.active

        RowLayout {
            id: heroRow

            Layout.fillWidth: true
            spacing: Tokens.spacing.medium
            visible: cpuCard.active || gpuCard.active || npuCard.active

            WrappedLoader {
                id: cpuCard

                active: Config.dashboard.performance.showCpu

                sourceComponent: HeroCard {
                    icon: "memory"
                    label: Tr.tr("CPU")
                    subLabel: Cpu.name
                    usage: Cpu.percentage
                    temperature: Cpu.temperature
                    accent: Colours.palette.primary

                    ServiceRef {
                        service: Cpu
                    }
                }
            }

            WrappedLoader {
                id: gpuCard

                active: Config.dashboard.performance.showGpu && (IntelGpu.available || Gpu.type !== GpuType.None)

                sourceComponent: HeroCard {
                    readonly property bool useIntelGpu: IntelGpu.available
                    readonly property bool showGpuClock: useIntelGpu && !IntelGpu.hasTemperature
                    property bool _intelRefHeld: false

                    icon: "desktop_windows"
                    label: Tr.tr("GPU")
                    subLabel: useIntelGpu ? (IntelGpu.name || Gpu.name) : (Gpu.name || (Gpu.detecting ? Tr.tr("Detecting GPU...") : Tr.trCtx("None", "GPU name")))
                    usage: useIntelGpu ? IntelGpu.percentage : Gpu.percentage
                    temperature: useIntelGpu ? IntelGpu.temperature : Gpu.temperature
                    accent: Colours.palette.secondary

                    detailIcon: showGpuClock ? "speed" : (temperature > 90 ? "thermometer_alert" : "thermometer")
                    detailIconColor: showGpuClock ? accent : (temperature > 90 ? Colours.palette.error : accent)
                    detailText: showGpuClock ? IntelGpu.freqText : Units.formatSensorTemp(temperature)
                    detailSubText: showGpuClock ? IntelGpu.maxFreqText : ""
                    detailProgress: showGpuClock ? IntelGpu.freqRatio : temperature / 100
                    detailIndeterminate: showGpuClock ? isNaN(IntelGpu.percentage) : (isNaN(usage) || isNaN(temperature))

                    ServiceRef {
                        service: useIntelGpu ? null : Gpu
                    }

                    Component.onCompleted: {
                        if (useIntelGpu) {
                            IntelGpu.ref();
                            _intelRefHeld = true;
                        }
                    }

                    Component.onDestruction: {
                        if (_intelRefHeld) {
                            IntelGpu.unref();
                            _intelRefHeld = false;
                        }
                    }
                }
            }

            WrappedLoader {
                id: npuCard

                active: Npu.available

                sourceComponent: HeroCard {
                    icon: "neurology"
                    label: Tr.tr("NPU")
                    subLabel: Npu.name
                    usage: Npu.percentage
                    accent: Colours.palette.tertiary

                    detailIcon: "speed"
                    detailText: Npu.freqText
                    detailSubText: Npu.maxFreqText
                    detailProgress: Npu.freqRatio
                    detailIndeterminate: isNaN(Npu.percentage)

                    Component.onCompleted: Npu.ref()
                    Component.onDestruction: Npu.unref()
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.medium
            visible: storageCard.active || networkCard.active || memoryCard.active || batteryCard.active

            WrappedLoader {
                id: storageCard

                active: Config.dashboard.performance.showStorage
                sourceComponent: StorageCard {}
            }

            WrappedLoader {
                id: networkCard

                active: Config.dashboard.performance.showNetwork
                sourceComponent: NetworkCard {}
            }

            WrappedLoader {
                id: memoryCard

                active: Config.dashboard.performance.showMemory
                sourceComponent: MemoryCard {}
            }

            WrappedLoader {
                id: batteryCard

                Layout.fillWidth: !storageCard.active && !networkCard.active && !memoryCard.active
                active: UPower.displayDevice.isLaptopBattery && Config.dashboard.performance.showBattery
                sourceComponent: BatteryTank {}
            }
        }
    }

    component WrappedLoader: Loader {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: active
    }
}
