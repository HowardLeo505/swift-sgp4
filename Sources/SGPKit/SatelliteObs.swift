/*
 * Copyright (c) 2026 howardleo <reganleo6666@gmail.com>
 * SPDX-License-Identifier: MIT
 *
 * Portions of this software are derived from sgp4,
 * originally licensed under the Apache License, Version 2.0.
 * Copyright (c) 2013 Daniel Warner <contact@danrw.com>.
 */

import Foundation
import SGP4LibWrapper

public struct ObsInfo {
  public let azimuth: Double
  public let elevation: Double
  public let range: Double
  public let rangeRate: Double
}

public struct SatelliteObs {
  public init() {}

  public func getLookAngle(deviceLocation: Position, tle: TLE, time: Date) throws -> ObsInfo {
    var observer = libsgp4.Observer(deviceLocation.toCoordGeogetic())

    let sgp4 = try tle.getSGP4()
    guard let eci = createEci(sgp4, dateTimeFrom(time)).value else {
      return .init(azimuth: 0, elevation: 0, range: 0, rangeRate: 0)
    }

    let topo = observer.GetLookAngle(eci)

    return .init(
      azimuth: topo.azimuth, elevation: topo.elevation, range: topo.range,
      rangeRate: topo.range_rate)
  }

  private func dateTimeFrom(_ date: Date) -> libsgp4.DateTime {
    var calendar = Calendar.current
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!

    let components = calendar.dateComponents(
      [.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)

    let year = Int32(components.year ?? 0)
    let month = Int32(components.month ?? 0)
    let day = Int32(components.day ?? 0)
    let hour = Int32(components.hour ?? 0)
    let minute = Int32(components.minute ?? 0)
    let second = Int32(components.second ?? 0)
    let micro = Int32(components.nanosecond ?? 0) / 1000

    var dateTime = libsgp4.DateTime(
      year,
      month,
      day,
      hour,
      minute,
      second
    )

    dateTime.Initialise(year, month, day, hour, minute, second, micro)

    return dateTime
  }

  private func dateFrom(_ dateTime: libsgp4.DateTime) -> Date {
    // 设置 UTC 时区，保持转换一致性
    var calendar = Calendar.current
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!

    // 提取 DateTime 组件
    var components = DateComponents()
    components.year = Int(dateTime.Year())
    components.month = Int(dateTime.Month())
    components.day = Int(dateTime.Day())
    components.hour = Int(dateTime.Hour())
    components.minute = Int(dateTime.Minute())
    components.second = Int(dateTime.Second())
    // 将微秒转换为纳秒
    components.nanosecond = Int(dateTime.Microsecond()) * 1000

    return calendar.date(from: components) ?? Date()
  }
}
