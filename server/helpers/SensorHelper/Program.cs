using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading;
using LibreHardwareMonitor.Hardware;

namespace SensorHelper
{
    internal sealed class UpdateVisitor : IVisitor
    {
        public void VisitComputer(IComputer computer)
        {
            computer.Traverse(this);
        }

        public void VisitHardware(IHardware hardware)
        {
            hardware.Update();
            foreach (var sub in hardware.SubHardware)
            {
                sub.Accept(this);
            }
        }

        public void VisitSensor(ISensor sensor) { }

        public void VisitParameter(IParameter parameter) { }
    }

    internal static class Program
    {
        private static readonly HashSet<SensorType> AllowedTypes = new HashSet<SensorType>
        {
            SensorType.Temperature,
            SensorType.Fan,
            SensorType.Load,
            SensorType.Clock,
            SensorType.Power,
            SensorType.SmallData,
            SensorType.Control,
        };

        private static void Main(string[] args)
        {
            var once = args.Contains("--once");
            try
            {
                Console.OutputEncoding = new UTF8Encoding(false);
            }
            catch
            {
                // Best effort: the protocol is UTF-8 JSON.
            }

            var stop = new ManualResetEventSlim(false);
            if (!once && Console.IsInputRedirected)
            {
                // The parent server holds our stdin open. EOF means the server is gone.
                var watcher = new Thread(() =>
                {
                    try
                    {
                        while (Console.In.ReadLine() != null) { }
                    }
                    catch
                    {
                        // ignore
                    }
                    stop.Set();
                }) { IsBackground = true, Name = "stdin-watcher" };
                watcher.Start();
            }

            Computer computer = null;
            try
            {
                computer = new Computer
                {
                    IsCpuEnabled = true,
                    IsGpuEnabled = true,
                    IsMotherboardEnabled = true,
                    IsControllerEnabled = true,
                    IsStorageEnabled = true,
                    IsMemoryEnabled = false,
                    IsNetworkEnabled = false,
                };
                computer.Open();
            }
            catch
            {
                computer = null;
            }

            while (!stop.IsSet)
            {
                if (computer != null)
                {
                    try
                    {
                        computer.Accept(new UpdateVisitor());
                        Console.WriteLine(BuildJson(computer));
                        Console.Out.Flush();
                    }
                    catch
                    {
                        // Keep the loop alive; a sensor failure must not kill telemetry.
                    }
                }
                if (once)
                {
                    break;
                }
                stop.Wait(1000);
            }

            if (computer != null)
            {
                try
                {
                    computer.Close();
                }
                catch
                {
                    // ignore
                }
            }
        }

        private static string BuildJson(Computer computer)
        {
            var sb = new StringBuilder(8192);
            sb.Append("{\"hardware\":[");
            var firstHardware = true;
            foreach (var hw in computer.Hardware)
            {
                AppendHardware(sb, hw, ref firstHardware);
            }
            sb.Append("]}");
            return sb.ToString();
        }

        private static void AppendHardware(StringBuilder sb, IHardware hw, ref bool firstHardware)
        {
            if (hw.Sensors.Length > 0)
            {
                if (!firstHardware)
                {
                    sb.Append(',');
                }
                firstHardware = false;
                sb.Append("{\"type\":");
                AppendString(sb, hw.HardwareType.ToString());
                sb.Append(",\"name\":");
                AppendString(sb, hw.Name ?? "");
                sb.Append(",\"sensors\":[");
                var firstSensor = true;
                foreach (var sensor in hw.Sensors)
                {
                    if (!AllowedTypes.Contains(sensor.SensorType))
                    {
                        continue;
                    }
                    if (!sensor.Value.HasValue)
                    {
                        continue;
                    }
                    var value = (double)sensor.Value.Value;
                    if (double.IsNaN(value) || double.IsInfinity(value))
                    {
                        continue;
                    }
                    if (!firstSensor)
                    {
                        sb.Append(',');
                    }
                    firstSensor = false;
                    sb.Append("{\"type\":");
                    AppendString(sb, sensor.SensorType.ToString());
                    sb.Append(",\"name\":");
                    AppendString(sb, sensor.Name ?? "");
                    sb.Append(",\"id\":");
                    AppendString(sb, sensor.Identifier != null ? sensor.Identifier.ToString() : "");
                    sb.Append(",\"value\":");
                    sb.Append(value.ToString("R", CultureInfo.InvariantCulture));
                    sb.Append('}');
                }
                sb.Append("]}");
            }
            foreach (var sub in hw.SubHardware)
            {
                AppendHardware(sb, sub, ref firstHardware);
            }
        }

        private static void AppendString(StringBuilder sb, string value)
        {
            sb.Append('"');
            foreach (var ch in value)
            {
                switch (ch)
                {
                    case '"': sb.Append("\\\""); break;
                    case '\\': sb.Append("\\\\"); break;
                    case '\b': sb.Append("\\b"); break;
                    case '\f': sb.Append("\\f"); break;
                    case '\n': sb.Append("\\n"); break;
                    case '\r': sb.Append("\\r"); break;
                    case '\t': sb.Append("\\t"); break;
                    default:
                        if (ch < 32)
                        {
                            sb.Append("\\u").Append(((int)ch).ToString("x4", CultureInfo.InvariantCulture));
                        }
                        else
                        {
                            sb.Append(ch);
                        }
                        break;
                }
            }
            sb.Append('"');
        }
    }
}
