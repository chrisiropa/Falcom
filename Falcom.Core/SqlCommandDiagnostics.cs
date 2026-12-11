using System.Data;
using System.Diagnostics;
using System.Globalization;
using Microsoft.Data.SqlClient;
using Microsoft.Data.SqlClient.Diagnostics;
using Microsoft.Extensions.Logging;

namespace Falcom;

// Beobachtet fehlgeschlagene SqlClient-Befehle zentral, auch wenn sie in einem Repository abgefangen werden.
internal sealed class SqlCommandDiagnostics : IObserver<DiagnosticListener>, IObserver<KeyValuePair<string, object?>>, IDisposable
{
   private readonly ILogger _logger;
   private readonly IDisposable _listeners;
   private readonly List<IDisposable> _subscriptions = [];

   public SqlCommandDiagnostics(ILogger logger)
   {
      _logger = logger;
      _listeners = DiagnosticListener.AllListeners.Subscribe(this);
   }

   public void OnNext(DiagnosticListener listener)
   {
      if (listener.Name == "SqlClientDiagnosticListener")
      {
         lock (_subscriptions)
            _subscriptions.Add(listener.Subscribe(this, name => name == SqlClientCommandError.Name));
      }
   }

   public void OnNext(KeyValuePair<string, object?> entry)
   {
      if (entry.Value is not SqlClientCommandError error || error.Command is not SqlCommand command)
         return;

      var parameters = string.Join(", ", command.Parameters.Cast<SqlParameter>().Select(parameter =>
         $"{parameter.ParameterName} ({parameter.SqlDbType}, {parameter.Direction}) = {FormatValue(parameter.Value)}"));
      var sqlDetails = error.Exception is SqlException sqlException
         ? string.Join("; ", sqlException.Errors.Cast<SqlError>().Select(e => $"Prozedur={e.Procedure}, Zeile={e.LineNumber}, Nummer={e.Number}"))
         : "";
      _logger.LogError(error.Exception,
         "0214|SQL-Befehl fehlgeschlagen. Typ={CommandType}; Befehl:\n{CommandText}\nParameter: {Parameters}\nSQL-Details: {SqlDetails}",
         command.CommandType, command.CommandText, parameters, sqlDetails);
   }

   private static string FormatValue(object? value) => value switch
   {
      null or DBNull => "NULL",
      byte[] bytes => $"<Binärdaten: {bytes.Length} Bytes>",
      _ => Convert.ToString(value, CultureInfo.InvariantCulture) ?? "NULL"
   };

   public void OnError(Exception error) { }
   public void OnCompleted() { }

   public void Dispose()
   {
      _listeners.Dispose();
      lock (_subscriptions)
      {
         foreach (var subscription in _subscriptions) subscription.Dispose();
         _subscriptions.Clear();
      }
   }
}
