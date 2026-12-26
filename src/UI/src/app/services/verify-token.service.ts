import { Injectable, inject } from '@angular/core';
import { HttpClient, HttpErrorResponse } from '@angular/common/http';
import { GenericResponse } from '../interfaces/generic-response';
import { catchError, map, Observable, of, throwError } from 'rxjs';
import { environment } from '../../environments/environment';

@Injectable({
  providedIn: 'root',
})
export class VerifyTokenService {
  private readonly apiUrl = `${environment.apiUrl}/api/authentication/verify-token`;

  private readonly http = inject(HttpClient);

  /** Emits false only when the API rejects the token. Any other failure says nothing about the token, so it stays an error. */
  isTokenValid(): Observable<boolean> {
    return this.verifyTokenViaAPI().pipe(
      map(() => true),
      catchError((error: unknown) =>
        error instanceof HttpErrorResponse && error.status === 401
          ? of(false)
          : throwError(() => error),
      ),
    );
  }

  verifyTokenViaAPI(): Observable<GenericResponse<object>> {
    return this.http.get<GenericResponse<object>>(this.apiUrl);
  }
}
