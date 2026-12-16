import { formatNumber } from "@/lib/format-utils";

type DeviceCounts = {
    windowsCount?: number | null;
    macOSCount?: number | null;
    iosCount?: number | null;
    androidCount?: number | null;
    linuxCount?: number | null;
};

export type DeviceCoverageRow = {
    os: string;
    total: number;
    covered: number;
    notCovered: number;
    unknown: number;
    label: string;
    available: boolean;
};

export const buildDeviceCoverageRows = (
    totals: DeviceCounts | null | undefined,
    installed: DeviceCounts | null | undefined,
): DeviceCoverageRow[] | null => {
    if (!totals) return null;

    const platforms = [
        { os: "Windows", key: "windowsCount" },
        { os: "macOS", key: "macOSCount" },
        { os: "iOS/iPadOS", key: "iosCount" },
        { os: "Android", key: "androidCount" },
        { os: "Linux", key: "linuxCount" },
    ] as const;

    return platforms.map(({ os, key }) => {
        const total = Math.max(0, Number(totals?.[key]) || 0);
        const installedCount = installed?.[key];
        const available = typeof installedCount === "number" && Number.isInteger(installedCount) && installedCount >= 0 && installedCount <= total;
        const covered = available ? installedCount : 0;
        const percent = total > 0 ? Math.round((covered / total) * 100) : 0;

        return {
            os,
            total,
            covered,
            notCovered: available ? total - covered : 0,
            unknown: available ? 0 : total,
            label: `${formatNumber(covered)}/${formatNumber(total)} (${percent}%)`,
            available,
        };
    });
};
