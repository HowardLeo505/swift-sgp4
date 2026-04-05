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

public struct Position {
  let latitude: Double
  let longtitude: Double
  let altitude: Double

  public init(latitude: Double, longtitude: Double, altitude: Double) {
    self.latitude = latitude
    self.longtitude = longtitude
    self.altitude = altitude
  }

  func toCoordGeogetic() -> libsgp4.CoordGeodetic {
    return libsgp4.CoordGeodetic(latitude, longtitude, altitude / 1000, false)
  }
}

public struct PassInfo {
  public let noradCatId: Int
  public let aosTime: Date
  //  let aosAzimuth: Double
  public let losTime: Date
  //  let losAzimuth: Double
  public let maxAltitude: Double
  public let maxElevation: Double
}

public struct SatellitePass {
  var devicePosition: Position

  public enum Error: Swift.Error, Equatable, Sendable {
    /// The provided TLE is invalid or cannot be parsed by the propagation engine.
    case tle
    /// The satellite state could not be computed due to a model or state error.
    case satellite
  }

  public init(devicePosition: Position) {
    self.devicePosition = devicePosition
  }

  func findMaxElevation(
    userGeo: libsgp4.CoordGeodetic, sgp4: libsgp4.SGP4, aos: libsgp4.DateTime, los: libsgp4.DateTime
  ) -> (maxElevation: Double, maxElevationTime: libsgp4.DateTime) {
    var obs = libsgp4.Observer(userGeo)

    var timeStep = (los - aos).TotalSeconds() / 9.0
    var currentTime = aos
    var time1 = aos
    var time2 = los
    var maxElevation = -99999999999999.0
    var maxElevationTime = libsgp4.DateTime()

    repeat {
      var running = true
      maxElevation = -99999999999999.0

      while running && currentTime < time2 {
        // 计算当前位置
        let eci = sgp4.FindPosition(currentTime)
        let topo = obs.GetLookAngle(eci)

        if topo.elevation > maxElevation {
          // 仰角仍在上升
          maxElevation = topo.elevation
          maxElevationTime = currentTime

          // 向后推进时间步进
          currentTime = currentTime.AddSeconds(timeStep)
          if currentTime > time2 {
            currentTime = time2
          }
        } else {
          // 开始下降，停止当前循环
          running = false
        }
      }

      // 将搜索范围缩小到当前最高点附近的区间
      time1 = currentTime.AddSeconds(-2.0 * timeStep)
      time2 = currentTime
      currentTime = time1

      // 重新计算更精细的时间步进
      timeStep = (time2 - time1).TotalSeconds() / 9.0

    } while timeStep > 1  // 步进大于1秒时继续精细搜索

    //    print("maxElevation: \(maxElevation); maxAltitude: \(maxAltitude)")
    //    print(maxElevationTime.ToString())

    return (maxElevation, maxElevationTime)
  }

  func findCrossingPoint(
    userGeo: libsgp4.CoordGeodetic, sgp4: libsgp4.SGP4, initialTime1: libsgp4.DateTime,
    initialTime2: libsgp4.DateTime, findingAos: Bool
  ) -> libsgp4.DateTime {
    var obs = libsgp4.Observer(userGeo)

    var time1 = initialTime1
    var time2 = initialTime2
    var middleTime = libsgp4.DateTime()

    var running = true
    var cnt = 0

    // 二分法查找地平线交叉点
    while running && cnt < 16 {
      cnt += 1
      let secondsDiff = (time2 - time1).TotalSeconds()
      middleTime = time1.AddSeconds(secondsDiff / 2.0)

      // 计算卫星位置和仰角
      let eci = sgp4.FindPosition(middleTime)
      let topo = obs.GetLookAngle(eci)

      if topo.elevation > 0.0 {
        // 卫星在地平线上
        if findingAos {
          time2 = middleTime
        } else {
          time1 = middleTime
        }
      } else {
        // 卫星在地平线下
        if findingAos {
          time1 = middleTime
        } else {
          time2 = middleTime
        }
      }

      // 精度达到1秒以内时停止
      if (time2 - time1).TotalSeconds() < 1.0 {
        running = false

        // 抹除微秒
        let us = middleTime.Microsecond()
        middleTime = middleTime.AddMicroseconds(Double(-us))

        // 向过境期间内步进1秒
        middleTime = middleTime.AddSeconds(findingAos ? 1 : -1)
      }
    }

    // 修正时间直到卫星刚好处于地平线以下
    running = true
    cnt = 0
    while running && cnt < 6 {
      cnt += 1
      let eci = sgp4.FindPosition(middleTime)
      let topo = obs.GetLookAngle(eci)

      if topo.elevation > 0 {
        middleTime = middleTime.AddSeconds(findingAos ? -1 : 1)
      } else {
        running = false
      }
    }

    return middleTime
  }

  public func calcPasses(tle: TLE, startDate: Date, endDate: Date, timeStep: Int) throws
    -> [PassInfo]
  {
    do {
      let sgp4 = try tle.getSGP4()
      var userGeo = devicePosition.toCoordGeogetic()
      var obs = libsgp4.Observer(userGeo)

      let startTime = dateTimeFrom(startDate)
      let endTime = dateTimeFrom(endDate)

      var previousTime = dateTimeFrom(startDate)
      var currentTime = dateTimeFrom(startDate)

      var aosTime = libsgp4.DateTime()
      var losTime = libsgp4.DateTime()
      var foundAos = false

      var passList: [PassInfo] = []

      while currentTime < endTime {
        var endOfPass = false

        // 计算卫星位置
        //        let eci = sgp4.FindPosition(currentTime)
        guard let eci = createEci(sgp4, currentTime).value else {
          return []
        }

        let topo = obs.GetLookAngle(eci)

        if !foundAos && topo.elevation > 0.0 {
          // 卫星进入地平线以上
          if startTime == currentTime {
            aosTime = startTime
          } else {
            // 查找具体的过境点
            aosTime = findCrossingPoint(
              userGeo: userGeo, sgp4: sgp4, initialTime1: previousTime, initialTime2: currentTime,
              findingAos: true)
          }
          foundAos = true
        } else if foundAos && topo.elevation < 0.0 {
          // 卫星落入地平线以下
          foundAos = false
          endOfPass = true

          losTime = findCrossingPoint(
            userGeo: userGeo, sgp4: sgp4, initialTime1: previousTime, initialTime2: currentTime,
            findingAos: false)

          //          var pd = PassDetails()
          //          pd.aos = aosTime
          //          pd.los = losTime
          let (maxElevation, maxElevationTime) = findMaxElevation(
            userGeo: userGeo, sgp4: sgp4, aos: aosTime, los: losTime)

          passList.append(
            PassInfo(
              noradCatId: try tle.getNoradCatId(),
              aosTime: dateFrom(aosTime),
              losTime: dateFrom(losTime),
              maxAltitude: sgp4.FindPosition(maxElevationTime).ToGeodetic().altitude,
              maxElevation: maxElevation * (180 / .pi)
            ))
        }

        previousTime = currentTime

        if endOfPass {
          // 结束过境后跳过30分钟
          currentTime = currentTime + libsgp4.TimeSpan(0, 30, 0)
        } else {
          // 按步进增加时间
          currentTime = currentTime + libsgp4.TimeSpan(0, 0, Int32(timeStep))
        }

        // 限制不超过结束时间
        if currentTime > endTime {
          currentTime = endTime
        }
      }

      if foundAos {
        // 搜索结束时卫星仍在地平线上
        //        var pd = PassDetails()
        //        pd.aos = aosTime
        //        pd.los = endTime
        let (maxElevation, maxElevationTime) = findMaxElevation(
          userGeo: userGeo, sgp4: sgp4, aos: aosTime, los: endTime)

        passList.append(
          PassInfo(
            noradCatId: try tle.getNoradCatId(),
            aosTime: dateFrom(aosTime),
            losTime: dateFrom(endTime),
            maxAltitude: sgp4.FindPosition(maxElevationTime).ToGeodetic().altitude,
            maxElevation: maxElevation * (180 / .pi)
          ))
      }

      return passList

    } catch {
      print(error)
    }

    return []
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
