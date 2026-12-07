# App Review draft

Sleep Bridge is an independent utility for compatible Casio watches. It uses standard CoreBluetooth and runs locally. It does not sign in to a Casio service or replace CASIO WATCHES.

## Review steps

1. Open Sleep Bridge and select **Пример фаз сна** (Sample sleep stages) to see a synthetic example without hardware. The example does not request HealthKit access or write records.
2. On eligible hardware, grant Bluetooth access and grant write access to Sleep in Apple Health. Select **Синхронизировать сон** after the watch records a complete night.
3. In Apple Health, inspect individual sleep samples from Sleep Bridge for the expected timestamps and categories. In Shortcuts, set up a daily Time of Day personal automation, choose Run Immediately and add **Синхронизировать сон Casio**. Use **Allow Running When Locked** where shown.
4. For a live demonstration, include a video of the validated model, the CASIO WATCHES graph, and the matching intervals in Apple Health. Supply hardware or additional review instructions if Apple requests them.

## Release evidence to attach

- Verified model and firmware list, plus timestamps and interval comparison for all four stages.
- Repeated locked-device runs and duplicate prevention on replay. Check Casio's next normal sync and existing history.
- Final review contact, screenshots, hosted privacy and support URLs, and Apple privacy responses.
- Russia enabled in App Store Connect and availability confirmed after release.

This draft describes the release target. The GM-H5600 must pass an on-device acceptance test before it is advertised as supported.
