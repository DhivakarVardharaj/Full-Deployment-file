# Harbor Registry

1. Create a Harbor project called library.
2. Create a dedicated robot account.
3. Configure Jenkins credentials as harbor-credentials.
4. Authenticate:

docker login harbor.example.com

5. Build:

docker build -f docker/python/Dockerfile \
  -t harbor.example.com/library/assessment-app:v1 .

6. Push:

docker push harbor.example.com/library/assessment-app:v1

7. Pull:

docker pull harbor.example.com/library/assessment-app:v1

Use TLS, robot accounts, immutable tags and vulnerability scanning.
Never commit registry passwords.
